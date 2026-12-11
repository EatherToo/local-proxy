package app

import (
	"context"
	"errors"
	"fmt"
	"net"
	"path/filepath"
	"sync"
	"time"

	"flashproxy.app/flashproxy/internal/cert"
	"flashproxy.app/flashproxy/internal/config"
	"flashproxy.app/flashproxy/internal/forward"
	"flashproxy.app/flashproxy/internal/localin"
	"flashproxy.app/flashproxy/internal/logx"
	"flashproxy.app/flashproxy/internal/platform"
	"flashproxy.app/flashproxy/internal/proxyhttp"
	"flashproxy.app/flashproxy/internal/recovery"
	"flashproxy.app/flashproxy/internal/router"
	"flashproxy.app/flashproxy/internal/sysproxy"
)

type Phase string

const (
	PhaseStopped           Phase = "stopped"
	PhaseStarting          Phase = "starting"
	PhaseRunning           Phase = "running"
	PhaseStopping          Phase = "stopping"
	PhaseError             Phase = "error"
	PhaseRecoveryRequired  Phase = "recovery_required"
)

type ModeError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

type ModeState struct {
	Phase            Phase      `json:"phase"`
	Enabled          bool       `json:"enabled"`
	ListenAddress    string     `json:"listen_address,omitempty"`
	SystemProxyState string     `json:"system_proxy_state,omitempty"`
	LastError        *ModeError `json:"last_error"`
}

type Coordinator struct {
	mu       sync.Mutex
	DataDir  string
	Store    *config.Store
	Config   config.Config
	Routes   *router.Publisher
	Proxy    *forward.Proxy
	Logs     *logx.Ring
	Requests *logx.RequestRing

	ModeA ModeState
	ModeB ModeState

	localB   *localin.Server
	drainingB map[*localin.Server]struct{}
	proxyA   *proxyhttp.Server
	auth     *cert.Authority
	cache    *cert.Cache
	trust    cert.TrustManager
	sys      sysproxy.Adapter
	journal  *sysproxy.Journal
	instance string
	token    string
	started  time.Time

	ControlListener net.Listener
	ControlPort     int
}

func NewCoordinator(dataDir string) (*Coordinator, error) {
	if err := platform.EnsureDir(dataDir, 0o700); err != nil {
		return nil, err
	}
	if err := platform.EnsureDir(platform.RunDir(dataDir), 0o700); err != nil {
		return nil, err
	}
	store := &config.Store{Path: platform.ConfigPath(dataDir)}
	cfg, err := store.LoadOrCreate()
	if err != nil {
		return nil, err
	}
	id, err := platform.NewInstanceID()
	if err != nil {
		return nil, err
	}
	token, err := platform.NewSessionToken()
	if err != nil {
		return nil, err
	}
	j, err := sysproxy.OpenJournal(filepath.Join(dataDir, "recovery", "journal.json"))
	if err != nil {
		return nil, err
	}
	c := &Coordinator{
		DataDir:  dataDir,
		Store:    store,
		Config:   cfg,
		Routes:   &router.Publisher{},
		Proxy:    forward.New(),
		Logs:     logx.NewRing(1000),
		Requests: logx.NewRequestRing(200),
		ModeA:    ModeState{Phase: PhaseStopped, Enabled: cfg.ModeA.Enabled, SystemProxyState: "off"},
		ModeB:    ModeState{Phase: PhaseStopped, Enabled: cfg.ModeB.Enabled},
		trust:    cert.DefaultTrust(filepath.Join(dataDir, "ca")),
		sys:      sysproxy.DefaultAdapter(),
		journal:  j,
		drainingB: make(map[*localin.Server]struct{}),
		instance: id,
		token:    token,
		started:  time.Now().UTC(),
	}
	c.publishRoutes(cfg)
	return c, nil
}

func (c *Coordinator) InstanceID() string { return c.instance }
func (c *Coordinator) Token() string      { return c.token }
func (c *Coordinator) StartedAt() time.Time { return c.started }

func (c *Coordinator) publishRoutes(cfg config.Config) {
	vr := config.Validate(cfg)
	if !vr.OK {
		return
	}
	c.Routes.Publish(router.Build(cfg.Revision, cfg.ModeB.LocalPort, vr.RulesA, vr.RulesB))
}

func (c *Coordinator) ApplyConfig(ctx context.Context, baseRevision uint64, candidate config.Config) (config.Config, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if baseRevision != c.Config.Revision {
		return c.Config, config.ErrRevisionConflict
	}
	config.FillDefaults(&candidate)
	vr := config.Validate(candidate)
	if !vr.OK {
		return c.Config, fmt.Errorf("config_invalid")
	}
	candidate.Version = config.SchemaVersion
	candidate.Revision = c.Config.Revision + 1
	// prepare B port change: bind new before closing old
	var newB *localin.Server
	needBRestart := c.ModeB.Phase == PhaseRunning && candidate.ModeB.LocalPort != c.Config.ModeB.LocalPort
	if needBRestart {
		h, err := localin.Listen(candidate.ModeB.LocalPort)
		if err != nil {
			return c.Config, err
		}
		newB = &localin.Server{Handle: h, Proxy: c.Proxy, Routes: c.Routes}
	}
	// prepare A proxy_port change: pre-bind before closing old
	var newAHandle *localin.ListenerHandle
	needARestart := c.ModeA.Phase == PhaseRunning && candidate.ModeA.ProxyPort != c.Config.ModeA.ProxyPort
	if needARestart {
		h, err := localin.Listen(candidate.ModeA.ProxyPort)
		if err != nil {
			if newB != nil {
				_ = newB.Handle.CloseAll()
			}
			return c.Config, err
		}
		newAHandle = h
	}
	prevSysEnabled := c.Config.ModeA.SystemProxyEnabled
	prevSysState := c.ModeA.SystemProxyState
	if err := c.Store.ConditionalCommit(baseRevision, candidate); err != nil {
		if newB != nil {
			_ = newB.Handle.CloseAll()
		}
		if newAHandle != nil {
			_ = newAHandle.CloseAll()
		}
		return c.Config, err
	}
	c.Config = candidate
	c.publishRoutes(candidate)
	if needBRestart {
		old := c.localB
		_ = newB.Start()
		c.localB = newB
		c.ModeB.ListenAddress = newB.Handle.Addr().String()
		if old != nil {
			c.retireModeB(old)
		}
	}
	if needARestart {
		old := c.proxyA
		c.proxyA = &proxyhttp.Server{Handle: newAHandle, Proxy: c.Proxy, Routes: c.Routes, Cache: c.cache}
		if err := c.proxyA.Start(); err != nil {
			_ = newAHandle.CloseAll()
			c.proxyA = old
			return c.Config, err
		}
		c.ModeA.ListenAddress = newAHandle.Addr().String()
		if old != nil {
			c.retireModeA(old)
		}
	}
	if c.ModeA.Phase == PhaseRunning {
		wantSys := candidate.ModeA.SystemProxyEnabled
		portChanged := needARestart
		sysToggled := wantSys != prevSysEnabled
		if wantSys && (sysToggled || portChanged || prevSysState != "on") {
			c.applySystemProxyLocked(ctx)
		} else if !wantSys && (prevSysState == "on" || prevSysState == "applying" || prevSysEnabled) {
			c.restoreSystemProxyLocked(ctx)
		}
	}
	c.ModeA.Enabled = candidate.ModeA.Enabled
	c.ModeB.Enabled = candidate.ModeB.Enabled
	c.Logs.Append(logx.Info, fmt.Sprintf("config applied revision=%d", candidate.Revision))
	return candidate, nil
}

// Called with c.mu held. Returning from Apply must not depend on an old SSE
// stream ending; explicitly stopping B still owns all retired connections.
func (c *Coordinator) retireModeB(old *localin.Server) {
	old.StopAccepting()
	c.drainingB[old] = struct{}{}
	go func() {
		_ = old.HTTP.Shutdown(context.Background())
		c.mu.Lock()
		delete(c.drainingB, old)
		c.mu.Unlock()
	}()
}

func (c *Coordinator) retireModeA(old *proxyhttp.Server) {
	if old.HTTP != nil {
		old.HTTP.SetKeepAlivesEnabled(false)
	}
	if old.Handle != nil {
		_ = old.Handle.StopAccepting()
	}
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if old.HTTP != nil {
			_ = old.HTTP.Shutdown(ctx)
		}
		if old.Handle != nil {
			_ = old.Handle.CloseAll()
		}
	}()
}

// applySystemProxyLocked applies system proxy to the current A listen address.
// Requires trusted CA; keeps A listening on failure.
func (c *Coordinator) applySystemProxyLocked(ctx context.Context) {
	if c.auth == nil {
		a, err := cert.EnsureCA(filepath.Join(c.DataDir, "ca"), c.instance[:8])
		if err != nil {
			c.ModeA.SystemProxyState = "off"
			c.ModeA.LastError = &ModeError{Code: "ca_error", Message: err.Error()}
			return
		}
		c.auth = a
		c.cache = cert.NewCache(a, 1024)
		if c.proxyA != nil {
			c.proxyA.Cache = c.cache
		}
	}
	st, err := c.trust.Status(ctx, c.auth.Cert.Raw)
	if err != nil || st.State != cert.TrustTrusted {
		c.ModeA.SystemProxyState = "off"
		c.ModeA.LastError = &ModeError{Code: "ca_not_trusted", Message: "根证书未信任，系统代理未开启"}
		return
	}
	host, portStr, err := net.SplitHostPort(c.ModeA.ListenAddress)
	if err != nil {
		c.ModeA.SystemProxyState = "error"
		c.ModeA.LastError = &ModeError{Code: "system_proxy_failed", Message: err.Error()}
		return
	}
	var pn int
	fmt.Sscanf(portStr, "%d", &pn)
	c.ModeA.SystemProxyState = "applying"
	tx := &sysproxy.Transaction{Adapter: c.sys, Journal: c.journal}
	if err := tx.Apply(ctx, sysproxy.Endpoint{Host: host, Port: pn}, 1); err != nil {
		c.ModeA.SystemProxyState = "error"
		c.ModeA.LastError = &ModeError{Code: "system_proxy_failed", Message: err.Error()}
		return
	}
	c.ModeA.SystemProxyState = "on"
	c.ModeA.LastError = nil
	_ = recovery.WriteLease(recovery.LeasePath(platform.RunDir(c.DataDir)), recovery.Lease{
		InstanceID: c.instance, KernelPID: 0, Generation: 1, ControlPort: c.ControlPort,
		JournalPath: c.journal.Path,
	})
}

func (c *Coordinator) restoreSystemProxyLocked(ctx context.Context) {
	if c.ModeA.SystemProxyState != "on" && c.ModeA.SystemProxyState != "applying" && c.ModeA.SystemProxyState != "error" {
		c.ModeA.SystemProxyState = "off"
		return
	}
	c.ModeA.SystemProxyState = "restoring"
	tx := &sysproxy.Transaction{Adapter: c.sys, Journal: c.journal}
	res, err := tx.Restore(ctx)
	if err != nil || (res.Status != sysproxy.RestoreRestored && res.Status != sysproxy.RestoreAlready) {
		c.ModeA.SystemProxyState = "error"
		c.ModeA.LastError = &ModeError{Code: "proxy_restore_failed", Message: "系统代理还原失败"}
		return
	}
	c.ModeA.SystemProxyState = "off"
	c.ModeA.LastError = nil
}

func (c *Coordinator) StartModeB(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ModeB.Phase == PhaseRunning {
		return nil
	}
	c.ModeB.Phase = PhaseStarting
	c.ModeB.LastError = nil
	h, err := localin.Listen(c.Config.ModeB.LocalPort)
	if err != nil {
		code, msg := listenFault(err)
		c.ModeB.Phase = PhaseError
		c.ModeB.LastError = &ModeError{Code: code, Message: msg}
		return err
	}
	c.localB = &localin.Server{Handle: h, Proxy: c.Proxy, Routes: c.Routes}
	if err := c.localB.Start(); err != nil {
		c.ModeB.Phase = PhaseError
		c.ModeB.LastError = &ModeError{Code: "start_failed", Message: err.Error()}
		return err
	}
	c.ModeB.Phase = PhaseRunning
	c.ModeB.ListenAddress = h.Addr().String()
	c.ModeB.LastError = nil
	c.ModeB.Enabled = true
	c.Config.ModeB.Enabled = true
	_ = c.persistLocked()
	return nil
}

func (c *Coordinator) StopModeB(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ModeB.Phase == PhaseStopped {
		c.ModeB.Enabled = false
		c.Config.ModeB.Enabled = false
		return c.persistLocked()
	}
	c.ModeB.Phase = PhaseStopping
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	if c.localB != nil {
		_ = c.localB.Shutdown(ctx)
		c.localB = nil
	}
	for retired := range c.drainingB {
		_ = retired.Shutdown(ctx)
	}
	c.ModeB.Phase = PhaseStopped
	c.ModeB.ListenAddress = ""
	c.ModeB.LastError = nil
	c.ModeB.Enabled = false
	c.Config.ModeB.Enabled = false
	return c.persistLocked()
}

func (c *Coordinator) StartModeA(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ModeA.Phase == PhaseRunning {
		return nil
	}
	c.ModeA.Phase = PhaseStarting
	c.ModeA.LastError = nil
	c.publishRoutes(c.Config)
	vr := config.Validate(c.Config)
	needCA := len(vr.RulesA) > 0 || c.Config.ModeA.SystemProxyEnabled
	if needCA {
		a, err := cert.EnsureCA(filepath.Join(c.DataDir, "ca"), c.instance[:8])
		if err != nil {
			c.ModeA.Phase = PhaseError
			c.ModeA.LastError = &ModeError{Code: "ca_error", Message: err.Error()}
			return err
		}
		c.auth = a
		c.cache = cert.NewCache(a, 1024)
	}
	h, err := localin.Listen(c.Config.ModeA.ProxyPort)
	if err != nil {
		code, msg := listenFault(err)
		c.ModeA.Phase = PhaseError
		c.ModeA.LastError = &ModeError{Code: code, Message: msg}
		return err
	}
	c.proxyA = &proxyhttp.Server{Handle: h, Proxy: c.Proxy, Routes: c.Routes, Cache: c.cache}
	if err := c.proxyA.Start(); err != nil {
		_ = h.CloseAll()
		c.proxyA = nil
		c.ModeA.Phase = PhaseError
		c.ModeA.LastError = &ModeError{Code: "start_failed", Message: err.Error()}
		return err
	}
	c.ModeA.ListenAddress = h.Addr().String()
	// Docs: block system-proxy apply until CA is trusted; mode can still listen.
	if c.Config.ModeA.SystemProxyEnabled {
		c.applySystemProxyLocked(ctx)
	} else {
		c.ModeA.SystemProxyState = "off"
	}
	c.ModeA.Phase = PhaseRunning
	c.ModeA.Enabled = true
	c.Config.ModeA.Enabled = true
	return c.persistLocked()
}

func (c *Coordinator) StopModeA(ctx context.Context) error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.ModeA.Phase == PhaseStopped {
		c.ModeA.Enabled = false
		c.Config.ModeA.Enabled = false
		return c.persistLocked()
	}
	c.ModeA.Phase = PhaseStopping
	if c.ModeA.SystemProxyState == "on" || c.ModeA.SystemProxyState == "applying" {
		c.ModeA.SystemProxyState = "restoring"
		tx := &sysproxy.Transaction{Adapter: c.sys, Journal: c.journal}
		res, err := tx.Restore(ctx)
		if err != nil || (res.Status != sysproxy.RestoreRestored && res.Status != sysproxy.RestoreAlready) {
			c.ModeA.Phase = PhaseRecoveryRequired
			c.ModeA.SystemProxyState = "error"
			c.ModeA.LastError = &ModeError{Code: "proxy_restore_failed", Message: "系统代理还原失败"}
			return fmt.Errorf("proxy_restore_failed")
		}
		c.ModeA.SystemProxyState = "off"
	}
	if c.proxyA != nil {
		_ = c.proxyA.Shutdown(ctx)
		c.proxyA = nil
	}
	c.ModeA.Phase = PhaseStopped
	c.ModeA.ListenAddress = ""
	c.ModeA.LastError = nil
	c.ModeA.Enabled = false
	c.Config.ModeA.Enabled = false
	return c.persistLocked()
}

func (c *Coordinator) persistLocked() error {
	return c.Store.Commit(c.Config)
}

func (c *Coordinator) Authority() *cert.Authority { return c.auth }
func (c *Coordinator) Trust() cert.TrustManager   { return c.trust }
func (c *Coordinator) SetTrust(t cert.TrustManager) { c.trust = t }

// SetSys injects a sysproxy adapter (tests use FakeAdapter; never touches real OS settings).
func (c *Coordinator) SetSys(a sysproxy.Adapter) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.sys = a
}

// LoadAuthorityIfPresent loads an on-disk CA without creating one.
// Used by /v1/cert/status so UI does not show not_created after a prior generate.
func (c *Coordinator) LoadAuthorityIfPresent() *cert.Authority {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.auth != nil {
		return c.auth
	}
	a, err := cert.LoadCA(filepath.Join(c.DataDir, "ca"))
	if err != nil {
		return nil
	}
	c.auth = a
	c.cache = cert.NewCache(a, 1024)
	return a
}

// EnsureAuthority lazily creates/loads the product CA and keeps it on the coordinator.
func (c *Coordinator) EnsureAuthority() (*cert.Authority, error) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.auth != nil {
		return c.auth, nil
	}
	a, err := cert.EnsureCA(filepath.Join(c.DataDir, "ca"), c.instance[:8])
	if err != nil {
		return nil, err
	}
	c.auth = a
	c.cache = cert.NewCache(a, 1024)
	return a, nil
}

func (c *Coordinator) Quit(ctx context.Context) error {
	_ = c.StopModeA(ctx)
	_ = c.StopModeB(ctx)
	_ = platform.RemoveDiscovery(platform.DiscoveryPath(c.DataDir))
	return nil
}

func listenFault(err error) (code, message string) {
	var le *localin.ListenError
	if errors.As(err, &le) {
		return le.Code, le.UserMessage()
	}
	return "listen_failed", err.Error()
}
