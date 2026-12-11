package app

import (
	"context"
	"errors"
	"fmt"
	"net"
	"testing"
	"time"

	"localproxy.app/localproxy/internal/cert"
	"localproxy.app/localproxy/internal/localin"
	"localproxy.app/localproxy/internal/sysproxy"
)

func freePort(t *testing.T) uint16 {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := uint16(ln.Addr().(*net.TCPAddr).Port)
	_ = ln.Close()
	return p
}

func TestStartModeA_BindsConfiguredProxyPort(t *testing.T) {
	c, err := NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	port := freePort(t)
	cand := c.Config
	cand.ModeA.ProxyPort = port
	cand.ModeA.SystemProxyEnabled = false
	cand.SetSingleGroupRules("")
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	if err := c.StartModeA(context.Background()); err != nil {
		t.Fatal(err)
	}
	defer c.StopModeA(context.Background())
	want := fmt.Sprintf("127.0.0.1:%d", port)
	if c.ModeA.Phase != PhaseRunning || c.ModeA.ListenAddress != want {
		t.Fatalf("phase=%s addr=%q want %s", c.ModeA.Phase, c.ModeA.ListenAddress, want)
	}
	conn, err := net.DialTimeout("tcp4", want, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_ = conn.Close()
}

func TestStartModeA_PortInUse(t *testing.T) {
	busy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer busy.Close()
	port := uint16(busy.Addr().(*net.TCPAddr).Port)

	c, err := NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	cand := c.Config
	cand.ModeA.ProxyPort = port
	cand.ModeA.SystemProxyEnabled = false
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	err = c.StartModeA(context.Background())
	if err == nil {
		t.Fatal("expected port_in_use")
	}
	var le *localin.ListenError
	if !errors.As(err, &le) || le.Code != "port_in_use" {
		t.Fatalf("want port_in_use got %v", err)
	}
	if c.ModeA.Phase != PhaseError || c.ModeA.ListenAddress != "" {
		t.Fatalf("phase=%s addr=%q", c.ModeA.Phase, c.ModeA.ListenAddress)
	}
	if c.ModeA.LastError == nil || c.ModeA.LastError.Code != "port_in_use" {
		t.Fatalf("last_error=%+v", c.ModeA.LastError)
	}
}

func TestApplyConfig_RunningModeAPortChange(t *testing.T) {
	c, err := NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	oldPort := freePort(t)
	cand := c.Config
	cand.ModeA.ProxyPort = oldPort
	cand.ModeA.SystemProxyEnabled = false
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	if err := c.StartModeA(context.Background()); err != nil {
		t.Fatal(err)
	}
	defer c.StopModeA(context.Background())

	busy, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	occupied := uint16(busy.Addr().(*net.TCPAddr).Port)
	failCand := c.Config
	failCand.ModeA.ProxyPort = occupied
	_, err = c.ApplyConfig(context.Background(), c.Config.Revision, failCand)
	if err == nil {
		t.Fatal("occupied port should fail")
	}
	var le *localin.ListenError
	if !errors.As(err, &le) || le.Code != "port_in_use" {
		t.Fatalf("want port_in_use got %v", err)
	}
	if c.ModeA.ListenAddress != fmt.Sprintf("127.0.0.1:%d", oldPort) {
		t.Fatalf("old listener lost: %s", c.ModeA.ListenAddress)
	}
	_ = busy.Close()

	newPort := occupied
	okCand := c.Config
	okCand.ModeA.ProxyPort = newPort
	saved, err := c.ApplyConfig(context.Background(), c.Config.Revision, okCand)
	if err != nil {
		t.Fatal(err)
	}
	want := fmt.Sprintf("127.0.0.1:%d", newPort)
	if saved.ModeA.ProxyPort != newPort || c.ModeA.ListenAddress != want || c.ModeA.Phase != PhaseRunning {
		t.Fatalf("saved=%+v phase=%s addr=%s", saved.ModeA, c.ModeA.Phase, c.ModeA.ListenAddress)
	}
	if ln, err := net.DialTimeout("tcp4", fmt.Sprintf("127.0.0.1:%d", oldPort), 200*time.Millisecond); err == nil {
		_ = ln.Close()
		t.Fatal("old A port still accepting")
	}
	conn, err := net.DialTimeout("tcp4", want, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_ = conn.Close()
}

func TestApplyConfig_RunningToggleSystemProxyWithoutStoppingListen(t *testing.T) {
	c, err := NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	fake := sysproxy.NewFakeAdapter(sysproxy.Snapshot{})
	c.SetSys(fake)
	tm := cert.NewMemoryTrust()
	c.SetTrust(tm)

	port := freePort(t)
	cand := c.Config
	cand.ModeA.ProxyPort = port
	cand.ModeA.SystemProxyEnabled = false
	cand.SetSingleGroupRules("")
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	if err := c.StartModeA(context.Background()); err != nil {
		t.Fatal(err)
	}
	defer c.StopModeA(context.Background())
	listenBefore := c.ModeA.ListenAddress
	if c.ModeA.SystemProxyState != "off" {
		t.Fatalf("state=%s", c.ModeA.SystemProxyState)
	}

	auth, err := c.EnsureAuthority()
	if err != nil {
		t.Fatal(err)
	}
	if err := tm.Install(context.Background(), auth.Fingerprint()); err != nil {
		t.Fatal(err)
	}

	onCand := c.Config
	onCand.ModeA.SystemProxyEnabled = true
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, onCand); err != nil {
		t.Fatal(err)
	}
	if c.ModeA.Phase != PhaseRunning || c.ModeA.ListenAddress != listenBefore {
		t.Fatalf("listen must stay: phase=%s addr=%s before=%s", c.ModeA.Phase, c.ModeA.ListenAddress, listenBefore)
	}
	if c.ModeA.SystemProxyState != "on" {
		t.Fatalf("want system_proxy on got %s err=%+v", c.ModeA.SystemProxyState, c.ModeA.LastError)
	}
	if v, ok := fake.Get("ProxyEnable"); !ok || v.Raw != "1" {
		t.Fatalf("fake apply missing: %+v", v)
	}

	offCand := c.Config
	offCand.ModeA.SystemProxyEnabled = false
	if _, err := c.ApplyConfig(context.Background(), c.Config.Revision, offCand); err != nil {
		t.Fatal(err)
	}
	if c.ModeA.Phase != PhaseRunning || c.ModeA.ListenAddress != listenBefore {
		t.Fatalf("restore must keep listen: phase=%s addr=%s", c.ModeA.Phase, c.ModeA.ListenAddress)
	}
	if c.ModeA.SystemProxyState != "off" {
		t.Fatalf("want off got %s", c.ModeA.SystemProxyState)
	}
	if _, ok := fake.Get("ProxyEnable"); ok {
		t.Fatal("ProxyEnable should be restored away")
	}
}
