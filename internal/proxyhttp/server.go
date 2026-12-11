package proxyhttp

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync/atomic"
	"time"

	"localproxy.app/localproxy/internal/cert"
	"localproxy.app/localproxy/internal/forward"
	"localproxy.app/localproxy/internal/localin"
	"localproxy.app/localproxy/internal/router"
)

type Server struct {
	Handle  *localin.ListenerHandle
	Proxy   *forward.Proxy
	Routes  *router.Publisher
	Cache   *cert.Cache
	HTTP    *http.Server
	Directs atomic.Uint64
}

func (s *Server) Start() error {
	s.HTTP = &http.Server{
		Handler:           http.HandlerFunc(s.serve),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       90 * time.Second,
		MaxHeaderBytes:    64 << 10,
	}
	go func() { _ = s.HTTP.Serve(&acceptWrapper{h: s.Handle}) }()
	return nil
}

type acceptWrapper struct{ h *localin.ListenerHandle }

func (a *acceptWrapper) Accept() (net.Conn, error) { return a.h.Accept() }
func (a *acceptWrapper) Close() error              { return a.h.StopAccepting() }
func (a *acceptWrapper) Addr() net.Addr            { return a.h.Addr() }

func (s *Server) serve(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodConnect {
		s.handleCONNECT(w, r)
		return
	}
	// absolute-form plain HTTP → direct if no match semantics: forward as absolute URL passthrough not implemented as reverse; treat as 400 unless absolute
	if r.URL.IsAbs() {
		http.Error(w, "plain http absolute passthrough limited", http.StatusBadRequest)
		return
	}
	http.Error(w, "non-CONNECT requires absolute form or use mode B", http.StatusBadRequest)
}

func (s *Server) handleCONNECT(w http.ResponseWriter, r *http.Request) {
	snap := s.Routes.Load()
	authority := r.Host
	if authority == "" {
		authority = r.URL.Host
	}
	var match router.Match
	var matched bool
	if snap != nil {
		match, matched = snap.LookupDomain(authority)
	}
	hj, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "hijack unsupported", http.StatusInternalServerError)
		return
	}

	if !matched {
		dialer := &net.Dialer{Timeout: 10 * time.Second}
		up, err := dialer.DialContext(r.Context(), "tcp", authority)
		if err != nil {
			http.Error(w, "dial failed", http.StatusBadGateway)
			return
		}
		client, bufrw, err := hj.Hijack()
		if err != nil {
			_ = up.Close()
			return
		}
		_, _ = io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n")
		if bufrw.Reader.Buffered() > 0 {
			peek, _ := bufrw.Peek(bufrw.Reader.Buffered())
			_, _ = up.Write(peek)
			_, _ = bufrw.Discard(len(peek))
		}
		s.Directs.Add(1)
		forward.CopyBidirectional(client, up)
		return
	}

	if s.Cache == nil {
		http.Error(w, "ca missing", http.StatusServiceUnavailable)
		return
	}
	host, _, _ := net.SplitHostPort(authority)
	if host == "" {
		host = authority
	}
	leaf, err := s.Cache.GetOrIssue(strings.ToLower(host))
	if err != nil {
		http.Error(w, "cert issue failed", http.StatusBadGateway)
		return
	}
	client, bufrw, err := hj.Hijack()
	if err != nil {
		return
	}
	_, _ = io.WriteString(client, "HTTP/1.1 200 Connection Established\r\n\r\n")
	raw := newPrefixedConn(client, bufrw.Reader)
	tlsCfg := &tls.Config{
		Certificates: []tls.Certificate{*leaf},
		NextProtos:   []string{"http/1.1"},
		MinVersion:   tls.VersionTLS12,
	}
	tlsConn := tls.Server(raw, tlsCfg)
	_ = tlsConn.SetDeadline(time.Now().Add(10 * time.Second))
	if err := tlsConn.HandshakeContext(r.Context()); err != nil {
		_ = tlsConn.Close()
		return
	}
	_ = tlsConn.SetDeadline(time.Time{})
	cs := tlsConn.ConnectionState()
	if cs.ServerName != "" && !strings.EqualFold(cs.ServerName, host) {
		_ = tlsConn.Close()
		return
	}
	srv := &http.Server{
		Handler: http.HandlerFunc(func(rw http.ResponseWriter, req *http.Request) {
			reqHost := req.Host
			if h, _, err := net.SplitHostPort(reqHost); err == nil {
				reqHost = h
			}
			if !strings.EqualFold(reqHost, host) {
				rw.WriteHeader(http.StatusMisdirectedRequest)
				_ = json.NewEncoder(rw).Encode(map[string]any{
					"error": map[string]string{"code": "host_mismatch", "message": "Host 与 CONNECT 不一致"},
				})
				return
			}
			cur := s.Routes.Load()
			if cur == nil || cur.Revision != match.Revision {
				if cur != nil {
					if _, ok := cur.LookupDomain(authority); !ok {
						rw.WriteHeader(http.StatusGone)
						_ = json.NewEncoder(rw).Encode(map[string]any{
							"error": map[string]string{"code": forward.CodeRouteRemoved, "message": "规则已删除"},
						})
						return
					}
				}
			}
			m2 := match
			if cur != nil {
				if m, ok := cur.LookupDomain(authority); ok {
					m2 = m
				}
			}
			m2.UpstreamPath = req.URL.Path
			if m2.UpstreamPath == "" {
				m2.UpstreamPath = "/"
			}
			m2.UpstreamRawPath = req.URL.EscapedPath()
			s.Proxy.Forward(rw, req, m2)
		}),
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       90 * time.Second,
	}
	_ = srv.Serve(&singleListener{c: tlsConn})
}

type singleListener struct {
	c    net.Conn
	done atomic.Bool
}

func (s *singleListener) Accept() (net.Conn, error) {
	if s.done.Swap(true) {
		return nil, net.ErrClosed
	}
	return s.c, nil
}

// Close must not close the accepted connection. http.Server.Serve defers
// Listener.Close as soon as Accept returns net.ErrClosed; closing c here
// races the serveConn goroutine and yields ERR_EMPTY_RESPONSE / EOF.
func (s *singleListener) Close() error { return nil }

func (s *singleListener) Addr() net.Addr { return s.c.LocalAddr() }

type prefixedConn struct {
	net.Conn
	r io.Reader
}

func newPrefixedConn(c net.Conn, br *bufio.Reader) net.Conn {
	if br.Buffered() == 0 {
		return c
	}
	return &prefixedConn{Conn: c, r: io.MultiReader(br, c)}
}

func (p *prefixedConn) Read(b []byte) (int, error) { return p.r.Read(b) }

func (s *Server) Shutdown(ctx context.Context) error {
	if s.HTTP != nil {
		_ = s.HTTP.Shutdown(ctx)
	}
	return s.Handle.CloseAll()
}

func (s *Server) AddrString() string {
	return fmt.Sprintf("%v", s.Handle.Addr())
}
