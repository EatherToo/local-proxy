package forward

import (
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"localproxy.app/localproxy/internal/router"
)

func TestPreflightDoesNotHitUpstream(t *testing.T) {
	hits := 0
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		w.WriteHeader(200)
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	m := router.Match{Route: router.Route{Backend: *u, InjectCORS: true}}
	p := New()
	req := httptest.NewRequest(http.MethodOptions, "http://127.0.0.1/x", nil)
	req.Header.Set("Origin", "https://app.example")
	req.Header.Set("Access-Control-Request-Method", "POST")
	rr := httptest.NewRecorder()
	p.Forward(rr, req, m)
	if hits != 0 {
		t.Fatal("preflight hit upstream")
	}
	if rr.Code != 204 {
		t.Fatalf("code=%d", rr.Code)
	}
	if rr.Header().Get("Access-Control-Allow-Origin") != "https://app.example" {
		t.Fatalf("cors=%v", rr.Header())
	}
}

func TestBusinessOPTIONSForwarded(t *testing.T) {
	hits := 0
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits++
		w.WriteHeader(200)
		_, _ = w.Write([]byte("ok"))
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	m := router.Match{Route: router.Route{Backend: *u, InjectCORS: true, Prefix: "/"}, UpstreamPath: "/"}
	p := New()
	req := httptest.NewRequest(http.MethodOptions, "http://127.0.0.1/", nil)
	// no ACR-Method → business OPTIONS
	rr := httptest.NewRecorder()
	p.Forward(rr, req, m)
	if hits != 1 {
		t.Fatalf("hits=%d", hits)
	}
}

func TestForwardGETAndAuthPassthrough(t *testing.T) {
	var gotAuth string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		w.Header().Set("Content-Type", "text/plain")
		_, _ = w.Write([]byte("hello"))
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	m := router.Match{Route: router.Route{Backend: *u, InjectCORS: true}, UpstreamPath: "/"}
	p := New()
	req := httptest.NewRequest(http.MethodGet, "http://127.0.0.1/", nil)
	req.Header.Set("Authorization", "Bearer secret-token")
	req.Header.Set("Origin", "https://app.example")
	rr := httptest.NewRecorder()
	p.Forward(rr, req, m)
	if gotAuth != "Bearer secret-token" {
		t.Fatalf("auth=%q", gotAuth)
	}
	if rr.Header().Get("Access-Control-Allow-Origin") != "https://app.example" {
		t.Fatal(rr.Header())
	}
	body, _ := io.ReadAll(rr.Body)
	if string(body) != "hello" {
		t.Fatalf("body=%s", body)
	}
}

func TestUpgradeRejected(t *testing.T) {
	u, _ := url.Parse("http://127.0.0.1:9")
	m := router.Match{Route: router.Route{Backend: *u}}
	p := New()
	req := httptest.NewRequest(http.MethodGet, "http://127.0.0.1/", nil)
	req.Header.Set("Connection", "Upgrade")
	req.Header.Set("Upgrade", "websocket")
	rr := httptest.NewRecorder()
	p.Forward(rr, req, m)
	if rr.Code != 501 || !strings.Contains(rr.Body.String(), CodeUpgrade) {
		t.Fatalf("%d %s", rr.Code, rr.Body.String())
	}
}

func TestSSEFlushes(t *testing.T) {
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/event-stream")
		w.WriteHeader(200)
		flusher := w.(http.Flusher)
		_, _ = w.Write([]byte("data: one\n\n"))
		flusher.Flush()
	}))
	defer up.Close()
	u, _ := url.Parse(up.URL)
	m := router.Match{Route: router.Route{Backend: *u}, UpstreamPath: "/"}
	p := New()
	req := httptest.NewRequest(http.MethodGet, "http://127.0.0.1/sse", nil)
	rr := httptest.NewRecorder()
	p.Forward(rr, req, m)
	if !strings.Contains(rr.Body.String(), "data: one") {
		t.Fatalf("body=%s", rr.Body.String())
	}
}
