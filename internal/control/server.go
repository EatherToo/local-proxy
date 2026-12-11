package control

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"localproxy.app/localproxy/internal/app"
	"localproxy.app/localproxy/internal/cert"
	"localproxy.app/localproxy/internal/config"
	"localproxy.app/localproxy/internal/localin"
	"localproxy.app/localproxy/internal/platform"
)

const KernelVersion = "0.1.0"

type Server struct {
	Coord   *app.Coordinator
	Bus     *EventBus
	Port    int
	ln      net.Listener
	http    *http.Server
	idem    sync.Map // key -> body hash / result
	quitOnce sync.Once
	quitCh  chan struct{}
}

func NewServer(c *app.Coordinator) *Server {
	return &Server{
		Coord:  c,
		Bus:    NewEventBus(c.InstanceID(), 4096),
		quitCh: make(chan struct{}),
	}
}

// Done is closed after /v1/app/quit finishes tearing down the control plane.
func (s *Server) Done() <-chan struct{} { return s.quitCh }

func (s *Server) signalQuit() {
	s.quitOnce.Do(func() { close(s.quitCh) })
}

func (s *Server) Start() error {
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return err
	}
	s.ln = ln
	s.Port = ln.Addr().(*net.TCPAddr).Port
	s.Coord.ControlListener = ln
	s.Coord.ControlPort = s.Port

	mux := http.NewServeMux()
	mux.HandleFunc("/v1/health", s.wrap(s.handleHealth))
	mux.HandleFunc("/v1/state", s.wrap(s.handleState))
	mux.HandleFunc("/v1/config", s.wrap(s.handleConfig))
	mux.HandleFunc("/v1/config/validate", s.wrap(s.handleValidate))
	mux.HandleFunc("/v1/modes/a/start", s.wrap(s.handleModeStart("a")))
	mux.HandleFunc("/v1/modes/a/stop", s.wrap(s.handleModeStop("a")))
	mux.HandleFunc("/v1/modes/b/start", s.wrap(s.handleModeStart("b")))
	mux.HandleFunc("/v1/modes/b/stop", s.wrap(s.handleModeStop("b")))
	mux.HandleFunc("/v1/urls/compose", s.wrap(s.handleCompose))
	mux.HandleFunc("/v1/cert/status", s.wrap(s.handleCertStatus))
	mux.HandleFunc("/v1/cert/export", s.wrap(s.handleCertExport))
	mux.HandleFunc("/v1/cert/install", s.wrap(s.handleCertInstall))
	mux.HandleFunc("/v1/cert/uninstall", s.wrap(s.handleCertUninstall))
	mux.HandleFunc("/v1/events", s.wrap(s.handleEvents))
	mux.HandleFunc("/v1/requests", s.wrap(s.handleRequests))
	mux.HandleFunc("/v1/logs", s.wrap(s.handleLogs))
	mux.HandleFunc("/v1/app/quit", s.wrap(s.handleQuit))

	s.http = &http.Server{Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	go func() { _ = s.http.Serve(ln) }()

	d := platform.Discovery{
		ProtocolVersion: platform.ProtocolVersion,
		InstanceID:      s.Coord.InstanceID(),
		PID:             platformPID(),
		ProcessStartTime: s.Coord.StartedAt().Format(time.RFC3339),
		Port:            s.Port,
		Token:           s.Coord.Token(),
	}
	return platform.PublishDiscovery(platform.DiscoveryPath(s.Coord.DataDir), d)
}

func platformPID() int {
	return int(time.Now().Unix()%100000) + 1 // replaced in main with os.Getpid
}

func (s *Server) SetPID(pid int) {
	// republish with real pid — called from main
	_ = platform.PublishDiscovery(platform.DiscoveryPath(s.Coord.DataDir), platform.Discovery{
		ProtocolVersion: platform.ProtocolVersion,
		InstanceID: s.Coord.InstanceID(), PID: pid,
		ProcessStartTime: s.Coord.StartedAt().Format(time.RFC3339),
		Port: s.Port, Token: s.Coord.Token(),
	})
}

func (s *Server) Shutdown(ctx context.Context) error {
	_ = platform.RemoveDiscovery(platform.DiscoveryPath(s.Coord.DataDir))
	if s.http != nil {
		return s.http.Shutdown(ctx)
	}
	return nil
}

type handlerFunc func(w http.ResponseWriter, r *http.Request, rid string)

func (s *Server) wrap(h handlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		rid := r.Header.Get("X-Request-ID")
		if rid == "" {
			rid = newID()
		}
		if err := s.authorize(r); err != nil {
			writeErr(w, rid, http.StatusUnauthorized, err)
			return
		}
		h(w, r, rid)
	}
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request, rid string) {
	writeOK(w, rid, HealthData{
		ProtocolVersion: 1, KernelVersion: KernelVersion,
		InstanceID: s.Coord.InstanceID(),
		StartedAt:  s.Coord.StartedAt().Format(time.RFC3339),
	})
}

func (s *Server) stateSnapshot() map[string]any {
	c := s.Coord
	return map[string]any{
		"instance_id":     c.InstanceID(),
		"config_revision": c.Config.Revision,
		"cursor":          s.Bus.Cursor(),
		"kernel":          map[string]any{"phase": "running", "version": KernelVersion},
		"modes": map[string]any{
			"a": c.ModeA,
			"b": c.ModeB,
		},
		"certificate": s.certStatusData(),
		"counters": map[string]any{
			"active_connections":   0,
			"active_requests":      0,
			"total_requests":       len(c.Requests.List(200)),
			"total_direct_tunnels": 0,
		},
		"recovery": map[string]any{"phase": "ready", "pending_transaction": false},
	}
}

func (s *Server) publishState() {
	s.Bus.Publish("state.changed", s.Coord.Config.Revision, map[string]any{
		"state": s.stateSnapshot(),
	})
}

func (s *Server) handleState(w http.ResponseWriter, r *http.Request, rid string) {
	writeOK(w, rid, s.stateSnapshot())
}

func (s *Server) handleConfig(w http.ResponseWriter, r *http.Request, rid string) {
	switch r.Method {
	case http.MethodGet:
		writeOK(w, rid, map[string]any{
			"config":   s.Coord.Config,
			"revision": s.Coord.Config.Revision,
		})
	case http.MethodPut:
		body, err := io.ReadAll(io.LimitReader(r.Body, 2<<20))
		if err != nil {
			writeErr(w, rid, 400, &APIError{Code: "invalid_request", Message: "读 body 失败"})
			return
		}
		var req ApplyRequest
		if err := json.Unmarshal(body, &req); err != nil {
			writeErr(w, rid, 400, &APIError{Code: "invalid_request", Message: "JSON 无效"})
			return
		}
		cfg, err := s.Coord.ApplyConfig(r.Context(), req.BaseRevision, req.Candidate)
		if err == config.ErrRevisionConflict {
			writeErr(w, rid, 409, &APIError{Code: "revision_conflict", Message: "revision 冲突", Details: map[string]any{"current_revision": s.Coord.Config.Revision}})
			return
		}
		if err != nil {
			if writeListenError(w, rid, cfg.Revision, err) {
				return
			}
			if err.Error() == "config_invalid" {
				vr := config.Validate(req.Candidate)
				writeErr(w, rid, 422, &APIError{Code: "config_invalid", Message: "配置包含错误", Details: map[string]any{"diagnostics": vr.Diagnostics}})
				return
			}
			writeErr(w, rid, 500, &APIError{Code: "apply_failed", Message: err.Error()})
			return
		}
		s.Bus.Publish("config.applied", cfg.Revision, map[string]any{"revision": cfg.Revision})
		s.publishState()
		writeOK(w, rid, map[string]any{"config": cfg, "revision": cfg.Revision})
	default:
		w.WriteHeader(http.StatusMethodNotAllowed)
	}
}

func writeListenError(w http.ResponseWriter, rid string, revision uint64, err error) bool {
	var bind *localin.ListenError
	if !errors.As(err, &bind) {
		return false
	}
	status := http.StatusServiceUnavailable
	if bind.Code == "port_in_use" {
		status = http.StatusConflict
	}
	writeErr(w, rid, status, &APIError{Code: bind.Code, Message: bind.UserMessage(), Details: map[string]any{"current_revision": revision}})
	return true
}

func (s *Server) handleValidate(w http.ResponseWriter, r *http.Request, rid string) {
	body, _ := io.ReadAll(io.LimitReader(r.Body, 2<<20))
	var req ValidateRequest
	_ = json.Unmarshal(body, &req)
	vr := config.Validate(req.Candidate)
	stale := req.BaseRevision != s.Coord.Config.Revision
	draftID := req.DraftID
	if draftID == "" {
		draftID = "anonymous"
	}
	sum := fmt.Sprintf("%x", body)
	if len(sum) > 16 {
		sum = sum[:16]
	}
	diagnostics := vr.Diagnostics
	if diagnostics == nil {
		diagnostics = []config.Diagnostic{}
	}
	writeOK(w, rid, map[string]any{
		"draft_id":         draftID,
		"content_hash":     sum,
		"valid":            vr.OK,
		"current_revision": s.Coord.Config.Revision,
		"stale_base":       stale,
		"diagnostics":      diagnostics,
		"preview":          buildValidatePreview(vr),
		"overridden":       buildValidateOverridden(vr),
	})
}

func (s *Server) handleModeStart(mode string) handlerFunc {
	return func(w http.ResponseWriter, r *http.Request, rid string) {
		var req ModeActionRequest
		_ = json.NewDecoder(r.Body).Decode(&req)
		if req.BaseRevision != s.Coord.Config.Revision {
			writeErr(w, rid, 409, &APIError{Code: "revision_conflict", Message: "revision 冲突"})
			return
		}
		var err error
		if mode == "a" {
			err = s.Coord.StartModeA(r.Context())
		} else {
			err = s.Coord.StartModeB(r.Context())
		}
		if err != nil {
			if writeListenError(w, rid, req.BaseRevision, err) {
				return
			}
			code := "start_failed"
			status := 500
			if err.Error() == "ca_not_trusted" {
				code = "ca_not_trusted"
				status = 409
			}
			writeErr(w, rid, status, &APIError{Code: code, Message: err.Error()})
			return
		}
		s.publishState()
		writeOK(w, rid, map[string]any{
			"modes":    map[string]any{"a": s.Coord.ModeA, "b": s.Coord.ModeB},
			"revision": s.Coord.Config.Revision,
		})
	}
}

func (s *Server) handleModeStop(mode string) handlerFunc {
	return func(w http.ResponseWriter, r *http.Request, rid string) {
		var req ModeActionRequest
		_ = json.NewDecoder(r.Body).Decode(&req)
		_ = req // stop ignores base_revision so stuck UI can always recover
		var err error
		if mode == "a" {
			err = s.Coord.StopModeA(r.Context())
		} else {
			err = s.Coord.StopModeB(r.Context())
		}
		if err != nil {
			s.publishState()
			writeErr(w, rid, 503, &APIError{Code: "stop_failed", Message: err.Error()})
			return
		}
		s.publishState()
		writeOK(w, rid, map[string]any{
			"ok":       true,
			"modes":    map[string]any{"a": s.Coord.ModeA, "b": s.Coord.ModeB},
			"revision": s.Coord.Config.Revision,
		})
	}
}

func (s *Server) handleCompose(w http.ResponseWriter, r *http.Request, rid string) {
	var req ComposeRequest
	_ = json.NewDecoder(r.Body).Decode(&req)
	snap := s.Coord.Routes.Load()
	res, err := snap.ComposeEntry(req.RuleID, req.ConfigRevision, req.Path, req.Query,
		false, false, false)
	if err != nil {
		code := err.Error()
		status := 400
		if code == "revision_conflict" {
			status = 409
		}
		if code == "rule_not_found" {
			status = 404
		}
		writeErr(w, rid, status, &APIError{Code: code, Message: code})
		return
	}
	writeOK(w, rid, res)
}

func (s *Server) certStatusData() any {
	a := s.Coord.Authority()
	if a == nil {
		a = s.Coord.LoadAuthorityIfPresent()
	}
	if a == nil {
		return map[string]any{"state": "not_created"}
	}
	st, _ := s.Coord.Trust().Status(context.Background(), a.Cert.Raw)
	st.FingerprintSHA256 = a.Fingerprint()
	st.NotAfter = a.Cert.NotAfter
	st.Subject = a.Cert.Subject.CommonName
	return st
}

func (s *Server) handleCertStatus(w http.ResponseWriter, r *http.Request, rid string) {
	writeOK(w, rid, s.certStatusData())
}

func (s *Server) handleCertExport(w http.ResponseWriter, r *http.Request, rid string) {
	a, err := s.Coord.EnsureAuthority()
	if err != nil {
		writeErr(w, rid, 500, &APIError{Code: "ca_error", Message: err.Error()})
		return
	}
	s.Bus.Publish("certificate.changed", s.Coord.Config.Revision, s.certStatusData())
	writeOK(w, rid, map[string]any{
		"filename":            "FlashProxy-root.crt",
		"format":              "pem",
		"certificate_pem":     string(cert.ExportPublicPEM(a)),
		"pem":                 string(cert.ExportPublicPEM(a)),
		"fingerprint_sha256":  a.Fingerprint(),
	})
}

func (s *Server) handleCertInstall(w http.ResponseWriter, r *http.Request, rid string) {
	var req CertActionRequest
	_ = json.NewDecoder(r.Body).Decode(&req)
	a, err := s.Coord.EnsureAuthority()
	if err != nil {
		writeErr(w, rid, 500, &APIError{Code: "ca_error", Message: err.Error()})
		return
	}
	if req.ExpectedFingerprint != "" && req.ExpectedFingerprint != a.Fingerprint() {
		writeErr(w, rid, 409, &APIError{Code: "certificate_changed", Message: "指纹不匹配"})
		return
	}
	if err := s.Coord.Trust().Install(r.Context(), a.Fingerprint()); err != nil {
		writeErr(w, rid, 500, &APIError{Code: "trust_install_failed", Message: err.Error()})
		return
	}
	s.Bus.Publish("certificate.changed", s.Coord.Config.Revision, s.certStatusData())
	writeOK(w, rid, map[string]any{
		"operation_id": newID(),
		"phase":        "succeeded",
		"kind":         "cert_install",
		"result":       map[string]any{"state": "trusted", "fingerprint_sha256": a.Fingerprint()},
	})
}

func (s *Server) handleCertUninstall(w http.ResponseWriter, r *http.Request, rid string) {
	var req CertActionRequest
	_ = json.NewDecoder(r.Body).Decode(&req)
	a := s.Coord.Authority()
	if a == nil {
		writeOK(w, rid, map[string]any{"operation_id": newID(), "phase": "succeeded", "kind": "cert_uninstall"})
		return
	}
	if req.ExpectedFingerprint != "" && req.ExpectedFingerprint != a.Fingerprint() {
		writeErr(w, rid, 409, &APIError{Code: "certificate_changed", Message: "指纹不匹配"})
		return
	}
	_ = s.Coord.Trust().Uninstall(r.Context(), a.Fingerprint())
	s.Bus.Publish("certificate.changed", s.Coord.Config.Revision, s.certStatusData())
	writeOK(w, rid, map[string]any{
		"operation_id": newID(),
		"phase":        "succeeded",
		"kind":         "cert_uninstall",
		"result":       map[string]any{"state": "untrusted"},
	})
}

func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request, rid string) {
	after := r.URL.Query().Get("after")
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.WriteHeader(200)
	ch, cancel, err := s.Bus.Subscribe(after)
	if err != nil {
		_ = writeSSE(w, Event{Type: "resync_required", InstanceID: s.Coord.InstanceID(), Time: time.Now().UTC().Format(time.RFC3339)})
		return
	}
	defer cancel()
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	flusher := w.(http.Flusher)
	flusher.Flush() // Confirm the subscription even when the kernel is idle.
	for {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			_, _ = fmt.Fprintf(w, ": heartbeat\n\n")
			flusher.Flush()
		case e, ok := <-ch:
			if !ok {
				return
			}
			if err := writeSSE(w, e); err != nil {
				return
			}
		}
	}
}

func (s *Server) handleRequests(w http.ResponseWriter, r *http.Request, rid string) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 {
		limit = 50
	}
	if limit > 200 {
		limit = 200
	}
	writeOK(w, rid, map[string]any{
		"items":      s.Coord.Requests.List(limit),
		"cursor":     s.Bus.Cursor(),
		"generation": 1,
	})
}

func (s *Server) handleLogs(w http.ResponseWriter, r *http.Request, rid string) {
	if r.Method == http.MethodDelete {
		gen := s.Coord.Logs.Clear()
		s.Bus.Publish("logs.cleared", s.Coord.Config.Revision, map[string]any{"generation": gen})
		writeOK(w, rid, map[string]any{"generation": gen})
		return
	}
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 {
		limit = 200
	}
	if limit > 1000 {
		limit = 1000
	}
	raw := s.Coord.Logs.List(limit)
	items := make([]map[string]any, 0, len(raw))
	gen := s.Coord.Logs.Generation()
	for _, e := range raw {
		items = append(items, map[string]any{
			"id":         fmt.Sprintf("%d", e.ID),
			"generation": gen,
			"time":       e.Time,
			"level":      string(e.Level),
			"message":    e.Message,
		})
	}
	writeOK(w, rid, map[string]any{
		"items":      items,
		"generation": gen,
		"cursor":     s.Bus.Cursor(),
	})
}

func (s *Server) handleQuit(w http.ResponseWriter, r *http.Request, rid string) {
	// Finish the 202 body before tearing down the control plane, otherwise the UI
	// may see a truncated response and refuse to terminate.
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusAccepted)
	_ = json.NewEncoder(w).Encode(Envelope{
		Data: map[string]any{
			"operation_id": newID(),
			"phase":        "accepted",
		},
		RequestID: rid,
	})
	if f, ok := w.(http.Flusher); ok {
		f.Flush()
	}
	go func() {
		time.Sleep(150 * time.Millisecond)
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		_ = s.Coord.Quit(ctx)
		_ = s.Shutdown(ctx)
		s.signalQuit()
	}()
}

func writeOK(w http.ResponseWriter, rid string, data any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(Envelope{Data: data, RequestID: rid})
}

func writeErr(w http.ResponseWriter, rid string, status int, err *APIError) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(Envelope{Error: err, RequestID: rid})
}

func newID() string {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func (s *Server) checkIdempotency(r *http.Request, body []byte) (any, bool, *APIError) {
	key := r.Header.Get("Idempotency-Key")
	if key == "" {
		return nil, false, nil
	}
	sum := fmt.Sprintf("%x", body)
	if v, ok := s.idem.Load(key); ok {
		prev := v.(string)
		if prev != sum {
			return nil, false, &APIError{Code: "idempotency_conflict", Message: "同 key 不同内容"}
		}
		return nil, true, nil
	}
	s.idem.Store(key, sum)
	return nil, false, nil
}

var _ = strings.TrimSpace
