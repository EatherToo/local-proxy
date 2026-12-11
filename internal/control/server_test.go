package control

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"localproxy.app/localproxy/internal/app"
)

func startTestServer(t *testing.T) (*Server, *app.Coordinator) {
	t.Helper()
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
	return s, c
}

func TestAuthHostOrigin(t *testing.T) {
	s, c := startTestServer(t)
	url := fmt.Sprintf("http://127.0.0.1:%d/v1/health", s.Port)

	req, _ := http.NewRequest(http.MethodGet, url, nil)
	req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req.Header.Set("Authorization", "Bearer "+c.Token())
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		t.Fatalf("status=%d", resp.StatusCode)
	}

	req2, _ := http.NewRequest(http.MethodGet, url, nil)
	req2.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req2.Header.Set("Authorization", "Bearer "+c.Token())
	req2.Header.Set("Origin", "https://evil.example")
	resp2, _ := http.DefaultClient.Do(req2)
	defer resp2.Body.Close()
	if resp2.StatusCode == 200 {
		t.Fatal("origin should be rejected")
	}

	req3, _ := http.NewRequest(http.MethodGet, url, nil)
	req3.Host = "localhost:" + itoa(s.Port)
	req3.Header.Set("Authorization", "Bearer "+c.Token())
	resp3, _ := http.DefaultClient.Do(req3)
	defer resp3.Body.Close()
	if resp3.StatusCode == 200 {
		t.Fatal("non 127.0.0.1 host rejected")
	}
}

func TestValidateAndApplyRevision(t *testing.T) {
	s, c := startTestServer(t)
	base := c.Config.Revision
	cand := c.Config
	cand.ModeB.Enabled = true
	cand.SetSingleGroupRules("https://openai.com  127.0.0.1:10087/openai\n")
	body, _ := json.Marshal(ApplyRequest{BaseRevision: base, Candidate: cand})
	req, _ := http.NewRequest(http.MethodPut, fmt.Sprintf("http://127.0.0.1:%d/v1/config", s.Port), bytes.NewReader(body))
	req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req.Header.Set("Authorization", "Bearer "+c.Token())
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		t.Fatalf("%d", resp.StatusCode)
	}
	// conflict — new request with stale base revision
	body2, _ := json.Marshal(ApplyRequest{BaseRevision: base, Candidate: cand})
	req2, _ := http.NewRequest(http.MethodPut, fmt.Sprintf("http://127.0.0.1:%d/v1/config", s.Port), bytes.NewReader(body2))
	req2.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req2.Header.Set("Authorization", "Bearer "+c.Token())
	req2.Header.Set("Content-Type", "application/json")
	resp2, err := http.DefaultClient.Do(req2)
	if err != nil {
		t.Fatal(err)
	}
	defer resp2.Body.Close()
	if resp2.StatusCode != 409 {
		t.Fatalf("want 409 got %d", resp2.StatusCode)
	}
	_ = filepath.Base(c.DataDir)
}

func TestModeBStartNoCA(t *testing.T) {
	s, c := startTestServer(t)
	c.Config.ModeB.LocalPort = 0 // will fail — use ephemeral via listen? local_port must be fixed
	// pick a free port by starting with default — may conflict; use high port
	cand := c.Config
	cand.ModeB.LocalPort = 17990
	cand.ModeB.Enabled = true
	_, err := c.ApplyConfig(t.Context(), c.Config.Revision, cand)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(ModeActionRequest{BaseRevision: c.Config.Revision})
	req, _ := http.NewRequest(http.MethodPost, fmt.Sprintf("http://127.0.0.1:%d/v1/modes/b/start", s.Port), bytes.NewReader(body))
	req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req.Header.Set("Authorization", "Bearer "+c.Token())
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		var env Envelope
		_ = json.NewDecoder(resp.Body).Decode(&env)
		t.Fatalf("%d %+v", resp.StatusCode, env.Error)
	}
	if c.Authority() != nil {
		t.Fatal("mode B must not create CA")
	}
	_ = httptest.NewRecorder()
}
