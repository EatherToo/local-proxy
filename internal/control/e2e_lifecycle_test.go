package control

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"path/filepath"
	"testing"
	"time"

	"flashproxy.app/flashproxy/internal/app"
	"flashproxy.app/flashproxy/internal/config"
)

func TestE2EModeLifecycleAndWireShapes(t *testing.T) {
	dir := t.TempDir()
	c, err := app.NewCoordinator(dir)
	if err != nil {
		t.Fatal(err)
	}
	s := NewServer(c)
	if err := s.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.Shutdown(t.Context()) })
	s.SetPID(1)

	base := fmt.Sprintf("http://127.0.0.1:%d", s.Port)
	token := c.Token()
	do := func(method, path string, body any) (int, map[string]any) {
		t.Helper()
		var rdr io.Reader
		if body != nil {
			b, _ := json.Marshal(body)
			rdr = bytes.NewReader(b)
		}
		req, err := http.NewRequest(method, base+path, rdr)
		if err != nil {
			t.Fatal(err)
		}
		req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Idempotency-Key", fmt.Sprintf("%s-%d", path, time.Now().UnixNano()))
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, _ := io.ReadAll(resp.Body)
		var env map[string]any
		if err := json.Unmarshal(raw, &env); err != nil {
			t.Fatalf("json %s: %v body=%s", path, err, raw)
		}
		data, _ := env["data"].(map[string]any)
		return resp.StatusCode, data
	}

	// --- wire shapes the Swift client requires ---
	st, state := do(http.MethodGet, "/v1/state", nil)
	if st != 200 {
		t.Fatalf("state status %d", st)
	}
	for _, key := range []string{"instance_id", "config_revision", "cursor", "kernel", "modes", "certificate", "counters", "recovery"} {
		if _, ok := state[key]; !ok {
			t.Fatalf("state missing %s: %#v", key, state)
		}
	}
	modes, _ := state["modes"].(map[string]any)
	for _, m := range []string{"a", "b"} {
		mode, _ := modes[m].(map[string]any)
		if mode["phase"] != "stopped" {
			t.Fatalf("mode %s phase=%v", m, mode["phase"])
		}
		// last_error must be null or object — never a bare string
		if v, ok := mode["last_error"]; ok && v != nil {
			if _, isObj := v.(map[string]any); !isObj {
				t.Fatalf("mode %s last_error must be object/null, got %#v", m, v)
			}
		}
	}

	st, cfg := do(http.MethodGet, "/v1/config", nil)
	if st != 200 {
		t.Fatalf("config status %d", st)
	}
	if _, ok := cfg["config"].(map[string]any); !ok {
		t.Fatalf("config envelope missing config: %#v", cfg)
	}
	if _, ok := cfg["revision"].(float64); !ok {
		t.Fatalf("config envelope missing revision: %#v", cfg)
	}

	st, reqs := do(http.MethodGet, "/v1/requests?limit=10", nil)
	if st != 200 {
		t.Fatalf("requests %d", st)
	}
	if _, ok := reqs["cursor"].(string); !ok {
		t.Fatalf("requests missing cursor: %#v", reqs)
	}

	st, logs := do(http.MethodGet, "/v1/logs?limit=10", nil)
	if st != 200 {
		t.Fatalf("logs %d", st)
	}
	if _, ok := logs["cursor"].(string); !ok {
		t.Fatalf("logs missing cursor: %#v", logs)
	}

	// Pick free ports for mode B and mode A proxy_port
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	lnA, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	proxyPort := lnA.Addr().(*net.TCPAddr).Port
	_ = lnA.Close()

	cand := c.Config
	cand.ModeB.LocalPort = uint16(port)
	cand.ModeB.Enabled = true
	cand.SetSingleGroupRules(fmt.Sprintf("https://example.com  127.0.0.1:%d/ex\n", port))
	cand.ModeA.SystemProxyEnabled = false
	cand.ModeA.ProxyPort = uint16(proxyPort)
	st, applied := do(http.MethodPut, "/v1/config", map[string]any{
		"base_revision": c.Config.Revision,
		"candidate":     cand,
	})
	if st != 200 {
		t.Fatalf("apply %d %#v", st, applied)
	}
	rev := uint64(applied["revision"].(float64))

	// Mode B start → running → stop → stopped
	st, startB := do(http.MethodPost, "/v1/modes/b/start", map[string]any{"base_revision": rev})
	if st != 200 {
		t.Fatalf("start b %d %#v", st, startB)
	}
	modesB, _ := startB["modes"].(map[string]any)
	b, _ := modesB["b"].(map[string]any)
	if b["phase"] != "running" || b["enabled"] != true {
		t.Fatalf("b after start: %#v", b)
	}
	listen, _ := b["listen_address"].(string)
	if listen == "" {
		t.Fatal("b listen_address empty")
	}
	// Port actually listening
	conn, err := net.DialTimeout("tcp4", listen, time.Second)
	if err != nil {
		t.Fatalf("dial b: %v", err)
	}
	_ = conn.Close()

	st, stopB := do(http.MethodPost, "/v1/modes/b/stop", map[string]any{"base_revision": rev})
	if st != 200 {
		t.Fatalf("stop b %d %#v", st, stopB)
	}
	modesB, _ = stopB["modes"].(map[string]any)
	b, _ = modesB["b"].(map[string]any)
	if b["phase"] != "stopped" || b["enabled"] != false {
		t.Fatalf("b after stop: %#v", b)
	}

	// Mode A without system proxy should start even if CA untrusted
	st, startA := do(http.MethodPost, "/v1/modes/a/start", map[string]any{"base_revision": c.Config.Revision})
	if st != 200 {
		t.Fatalf("start a %d %#v", st, startA)
	}
	modesA, _ := startA["modes"].(map[string]any)
	a, _ := modesA["a"].(map[string]any)
	if a["phase"] != "running" {
		t.Fatalf("a after start: %#v", a)
	}
	st, stopA := do(http.MethodPost, "/v1/modes/a/stop", map[string]any{"base_revision": 0})
	if st != 200 {
		t.Fatalf("stop a %d %#v", st, stopA)
	}
	modesA, _ = stopA["modes"].(map[string]any)
	a, _ = modesA["a"].(map[string]any)
	if a["phase"] != "stopped" {
		t.Fatalf("a after stop: %#v", a)
	}

	// Toggle twice more to catch "can't turn off" regressions
	for i := 0; i < 2; i++ {
		st, _ = do(http.MethodPost, "/v1/modes/b/start", map[string]any{"base_revision": c.Config.Revision})
		if st != 200 {
			t.Fatalf("re-start b #%d status %d", i, st)
		}
		st, _ = do(http.MethodPost, "/v1/modes/b/stop", map[string]any{"base_revision": 999999})
		if st != 200 {
			t.Fatalf("re-stop b #%d must ignore stale revision, status %d", i, st)
		}
	}

	_ = filepath.Base(dir)
	_ = config.SchemaVersion
}
