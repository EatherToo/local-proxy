package proxyhttp

import (
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
	"time"

	"flashproxy.app/flashproxy/internal/cert"
	"flashproxy.app/flashproxy/internal/config"
	"flashproxy.app/flashproxy/internal/forward"
	"flashproxy.app/flashproxy/internal/localin"
	"flashproxy.app/flashproxy/internal/router"
)

func TestTerminatedCONNECT_ForwardsHTTPResponse(t *testing.T) {
	var sawHost string
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sawHost = r.Host
		_, _ = io.WriteString(w, "pong-from-backend")
	}))
	defer upstream.Close()

	upURL, err := url.Parse(upstream.URL)
	if err != nil {
		t.Fatal(err)
	}

	dir := t.TempDir()
	auth, err := cert.EnsureCA(dir, "test")
	if err != nil {
		t.Fatal(err)
	}
	cache := cert.NewCache(auth, 16)
	pub := &router.Publisher{}
	pub.Publish(router.Build(1, 10087, []config.CompiledRule{{
		Line: 1,
		Mode: config.ModeA,
		Entry: config.NormalizedEntry{
			Mode: config.ModeA, Key: "a:entry.test:443", Host: "entry.test", Port: 443,
		},
		Backend: config.NormalizedBackend{URL: *upURL, Display: upstream.URL},
	}}, nil))

	h, err := localin.Listen(0)
	if err != nil {
		t.Fatal(err)
	}
	srv := &Server{Handle: h, Proxy: forward.New(), Routes: pub, Cache: cache}
	if err := srv.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = srv.Shutdown(t.Context()) }()

	proxyURL, err := url.Parse("http://" + h.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	client := &http.Client{
		Transport: &http.Transport{
			Proxy: http.ProxyURL(proxyURL),
			TLSClientConfig: &tls.Config{
				InsecureSkipVerify: true, // leaf is product-CA signed
				ServerName:         "entry.test",
			},
			DialContext: (&net.Dialer{Timeout: 3 * time.Second}).DialContext,
		},
		Timeout: 5 * time.Second,
	}
	req, err := http.NewRequest(http.MethodGet, "https://entry.test/", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := client.Do(req)
	if err != nil {
		t.Fatalf("proxied GET: %v", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 {
		t.Fatalf("status=%d body=%q", resp.StatusCode, body)
	}
	if string(body) != "pong-from-backend" {
		t.Fatalf("body=%q host=%q", body, sawHost)
	}
	if sawHost == "" {
		t.Fatal("upstream was not hit")
	}
}

func TestSingleListenerCloseDoesNotCloseAcceptedConn(t *testing.T) {
	c1, c2 := net.Pipe()
	defer c2.Close()
	l := &singleListener{c: c1}
	got, err := l.Accept()
	if err != nil {
		t.Fatal(err)
	}
	if err := l.Close(); err != nil {
		t.Fatal(err)
	}
	// Writing on the accepted side must still work after Listener.Close.
	done := make(chan error, 1)
	go func() {
		_, err := got.Write([]byte("still-open"))
		done <- err
	}()
	buf := make([]byte, 10)
	_ = c2.SetReadDeadline(time.Now().Add(time.Second))
	n, err := c2.Read(buf)
	if err != nil {
		t.Fatalf("peer read after Close: %v", err)
	}
	if string(buf[:n]) != "still-open" {
		t.Fatalf("got %q", buf[:n])
	}
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("accepted write: %v", err)
		}
	case <-time.After(time.Second):
		t.Fatal("write blocked")
	}
}
