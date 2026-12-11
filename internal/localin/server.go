package localin

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"strings"
	"time"

	"flashproxy.app/flashproxy/internal/forward"
	"flashproxy.app/flashproxy/internal/router"
)

type Server struct {
	Handle   *ListenerHandle
	Proxy    *forward.Proxy
	Routes   *router.Publisher
	HTTP     *http.Server
	OnRequest func(meta RequestMeta)
}

type RequestMeta struct {
	Method string
	Path   string
	Status int
	Mode   string
}

func (s *Server) Start() error {
	mux := http.NewServeMux()
	mux.HandleFunc("/", s.serve)
	s.HTTP = &http.Server{
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    64 << 10,
		ConnContext: func(ctx context.Context, c net.Conn) context.Context {
			return ctx
		},
	}
	go func() {
		_ = s.HTTP.Serve(s.Handle.ln)
	}()
	return nil
}

func (s *Server) serve(w http.ResponseWriter, r *http.Request) {
	host := r.Host
	h, p, err := net.SplitHostPort(host)
	if err != nil {
		h = host
		p = ""
	}
	if h != "127.0.0.1" && !strings.EqualFold(h, "localhost") {
		http.Error(w, "forbidden host", http.StatusForbidden)
		return
	}
	snap := s.Routes.Load()
	if snap == nil {
		writeJSON(w, 503, "not_ready", "路由未就绪")
		return
	}
	port := snap.LocalPort
	if p != "" {
		var pn int
		_, _ = fmtSscanf(p, &pn)
		if pn != 0 {
			port = uint16(pn)
		}
	}
	m, err := snap.LookupLocal(port, r.URL.EscapedPath())
	if err != nil {
		if err.Error() == "ambiguous_path" {
			writeJSON(w, 400, "ambiguous_path", "非法路径")
			return
		}
		writeJSON(w, 404, "not_found", "无匹配规则")
		return
	}
	if s.OnRequest != nil {
		s.OnRequest(RequestMeta{Method: r.Method, Path: r.URL.Path, Mode: "b"})
	}
	s.Proxy.Forward(w, r, m)
}

func writeJSON(w http.ResponseWriter, status int, code, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"error": map[string]string{"code": code, "message": msg},
	})
}

func fmtSscanf(p string, pn *int) (int, error) {
	n := 0
	for i := 0; i < len(p); i++ {
		if p[i] < '0' || p[i] > '9' {
			return 0, net.InvalidAddrError("bad port")
		}
		n = n*10 + int(p[i]-'0')
	}
	*pn = n
	return 1, nil
}

// StopAccepting is synchronous: neither new TCP clients nor subsequent
// keep-alive requests should use a retired port. In-flight responses survive.
func (s *Server) StopAccepting() {
	if s.HTTP != nil {
		s.HTTP.SetKeepAlivesEnabled(false)
	}
	_ = s.Handle.StopAccepting()
}

func (s *Server) Shutdown(ctx context.Context) error {
	s.StopAccepting()
	if s.HTTP == nil {
		return nil
	}
	err := s.HTTP.Shutdown(ctx)
	if ctx.Err() != nil {
		// Explicit stop, unlike port changes, has a finite drain window.
		_ = s.HTTP.Close()
	}
	if errors.Is(err, net.ErrClosed) {
		return nil // StopAccepting closed the listener before Shutdown.
	}
	return err
}
