package control

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"testing"

	"localproxy.app/localproxy/internal/app"
	"localproxy.app/localproxy/internal/cert"
)

func TestCertStatusLoadsExistingCAFromDisk(t *testing.T) {
	dir := t.TempDir()
	if _, err := cert.EnsureCA(filepath.Join(dir, "ca"), "deadbeef"); err != nil {
		t.Fatal(err)
	}
	c, err := app.NewCoordinator(dir)
	if err != nil {
		t.Fatal(err)
	}
	if c.Authority() != nil {
		t.Fatal("authority should be lazy; not loaded until status/export")
	}
	s := NewServer(c)
	if err := s.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = s.Shutdown(t.Context()) })

	req, err := http.NewRequest(http.MethodGet, fmt.Sprintf("http://127.0.0.1:%d/v1/cert/status", s.Port), nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req.Header.Set("Authorization", "Bearer "+c.Token())
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 {
		t.Fatalf("status=%d body=%s", resp.StatusCode, raw)
	}
	var env struct {
		Data struct {
			State             string `json:"state"`
			FingerprintSHA256 string `json:"fingerprint_sha256"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &env); err != nil {
		t.Fatal(err)
	}
	if env.Data.State == "not_created" {
		t.Fatalf("expected on-disk CA to surface, got not_created: %s", raw)
	}
	if env.Data.FingerprintSHA256 == "" {
		t.Fatalf("missing fingerprint: %s", raw)
	}
}
