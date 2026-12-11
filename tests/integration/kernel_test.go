package integration

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"testing"
	"time"

	"localproxy.app/localproxy/internal/app"
	"localproxy.app/localproxy/internal/config"
	"localproxy.app/localproxy/internal/control"
)

func TestKernelModeBProxy(t *testing.T) {
	upLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	upPort := upLn.Addr().(*net.TCPAddr).Port
	up := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") == "" {
			t.Error("missing auth")
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"ok":true}`))
	})}
	go func() { _ = up.Serve(upLn) }()
	defer up.Close()

	dir := t.TempDir()
	coord, err := app.NewCoordinator(dir)
	if err != nil {
		t.Fatal(err)
	}
	srv := control.NewServer(coord)
	if err := srv.Start(); err != nil {
		t.Fatal(err)
	}
	defer srv.Shutdown(t.Context())

	bPort := freePort(t)
	cand := coord.Config
	cand.ModeB.LocalPort = uint16(bPort)
	cand.ModeB.Enabled = true
	cand.SetSingleGroupRules(fmt.Sprintf("http://127.0.0.1:%d  127.0.0.1:%d/mock\n", upPort, bPort))
	cand.ModeB.InjectCORS = true
	if _, err := coord.ApplyConfig(t.Context(), coord.Config.Revision, cand); err != nil {
		t.Fatal(err)
	}
	if err := coord.StartModeB(t.Context()); err != nil {
		t.Fatal(err)
	}
	defer coord.StopModeB(t.Context())

	if coord.Authority() != nil {
		t.Fatal("B must not create CA")
	}

	client := &http.Client{Timeout: 5 * time.Second}
	req, _ := http.NewRequest(http.MethodPost, fmt.Sprintf("http://127.0.0.1:%d/mock/v1/chat", bPort), bytes.NewReader([]byte(`{}`)))
	req.Header.Set("Authorization", "Bearer test-secret")
	req.Header.Set("Origin", "https://front.test")
	resp, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || !bytes.Contains(body, []byte(`ok`)) {
		t.Fatalf("%d %s", resp.StatusCode, body)
	}
	if resp.Header.Get("Access-Control-Allow-Origin") != "https://front.test" {
		t.Fatalf("cors=%v", resp.Header)
	}

	// control health
	hreq, _ := http.NewRequest(http.MethodGet, fmt.Sprintf("http://127.0.0.1:%d/v1/health", srv.Port), nil)
	hreq.Host = fmt.Sprintf("127.0.0.1:%d", srv.Port)
	hreq.Header.Set("Authorization", "Bearer "+coord.Token())
	hresp, err := client.Do(hreq)
	if err != nil {
		t.Fatal(err)
	}
	defer hresp.Body.Close()
	if hresp.StatusCode != 200 {
		t.Fatalf("health %d", hresp.StatusCode)
	}
	_ = config.SchemaVersion
	var env map[string]any
	_ = json.NewDecoder(hresp.Body).Decode(&env)
}

func freePort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	p := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return p
}
