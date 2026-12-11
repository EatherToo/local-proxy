package integration

import (
	"context"
	"fmt"
	"net"
	"testing"
	"time"

	"flashproxy.app/flashproxy/internal/app"
	"flashproxy.app/flashproxy/internal/cert"
	"flashproxy.app/flashproxy/internal/control"
	"flashproxy.app/flashproxy/internal/sysproxy"
)

func TestModeAProxyPortStartAndRuntimeSwitch(t *testing.T) {
	c, err := app.NewCoordinator(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	fake := sysproxy.NewFakeAdapter(sysproxy.Snapshot{})
	c.SetSys(fake)
	tm := cert.NewMemoryTrust()
	c.SetTrust(tm)

	s := control.NewServer(c)
	if err := s.Start(); err != nil {
		t.Fatal(err)
	}
	defer s.Shutdown(context.Background())

	oldPort := freePort(t)
	cand := c.Config
	cand.ModeA.ProxyPort = uint16(oldPort)
	cand.ModeA.SystemProxyEnabled = false
	cand.SetSingleGroupRules("")
	if _, err := c.ApplyConfig(t.Context(), c.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	if err := c.StartModeA(t.Context()); err != nil {
		t.Fatal(err)
	}
	defer c.StopModeA(context.Background())
	if c.ModeA.ListenAddress != fmt.Sprintf("127.0.0.1:%d", oldPort) {
		t.Fatalf("addr=%s", c.ModeA.ListenAddress)
	}

	newPort := freePort(t)
	next := c.Config
	next.ModeA.ProxyPort = uint16(newPort)
	saved, err := c.ApplyConfig(t.Context(), c.Config.Revision, next)
	if err != nil {
		t.Fatal(err)
	}
	if saved.ModeA.ProxyPort != uint16(newPort) || c.ModeA.ListenAddress != fmt.Sprintf("127.0.0.1:%d", newPort) {
		t.Fatalf("saved=%+v addr=%s", saved.ModeA, c.ModeA.ListenAddress)
	}

	auth, err := c.EnsureAuthority()
	if err != nil {
		t.Fatal(err)
	}
	if err := tm.Install(t.Context(), auth.Fingerprint()); err != nil {
		t.Fatal(err)
	}
	withProxy := c.Config
	withProxy.ModeA.SystemProxyEnabled = true
	if _, err := c.ApplyConfig(t.Context(), c.Config.Revision, withProxy); err != nil {
		t.Fatal(err)
	}
	if c.ModeA.SystemProxyState != "on" || c.ModeA.Phase != app.PhaseRunning {
		t.Fatalf("state=%s phase=%s err=%+v", c.ModeA.SystemProxyState, c.ModeA.Phase, c.ModeA.LastError)
	}
	v, ok := fake.Get("ProxyServer")
	if !ok || v.Raw == "" {
		t.Fatal("expected system proxy apply")
	}
	wantServer := fmt.Sprintf("http=127.0.0.1:%d;https=127.0.0.1:%d", newPort, newPort)
	if v.Raw != wantServer {
		t.Fatalf("ProxyServer=%q want %q", v.Raw, wantServer)
	}

	// ensure listen still works
	conn, err := net.DialTimeout("tcp4", c.ModeA.ListenAddress, time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_ = conn.Close()
}
