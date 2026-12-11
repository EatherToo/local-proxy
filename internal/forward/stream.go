package forward

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httputil"
	"strings"
	"time"

	"flashproxy.app/flashproxy/internal/router"
)

type Proxy struct {
	Transport *http.Transport
	Limiter   *Limiter
}

func New() *Proxy {
	return &Proxy{Transport: NewTransport(), Limiter: &Limiter{}}
}

func (p *Proxy) Forward(w http.ResponseWriter, r *http.Request, m router.Match) {
	if IsUpgrade(r) {
		WriteError(w, http.StatusNotImplemented, CodeUpgrade, "一期不支持 Upgrade")
		return
	}
	if m.Route.InjectCORS && IsPreflight(r) {
		HandlePreflight(w, r)
		return
	}
	if !p.Limiter.Acquire() {
		w.Header().Set("Retry-After", "1")
		WriteError(w, http.StatusServiceUnavailable, CodeCapacity, "出站并发已满")
		return
	}
	defer p.Limiter.Release()

	rp := &httputil.ReverseProxy{
		Rewrite: func(pr *httputil.ProxyRequest) {
			ApplyRequestRewrite(pr.Out, m, pr.In)
		},
		Transport:     p.Transport,
		FlushInterval: -1,
		ModifyResponse: func(resp *http.Response) error {
			if m.Route.InjectCORS {
				InjectCORS(resp.Header, r)
			}
			RewriteModeBRedirect(resp, m, r)
			return nil
		},
		ErrorHandler: func(rw http.ResponseWriter, req *http.Request, err error) {
			if errors.Is(err, context.Canceled) || errors.Is(req.Context().Err(), context.Canceled) {
				return
			}
			code := CodeUpstreamConnect
			status := http.StatusBadGateway
			msg := "上游连接失败"
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				code = CodeUpstreamHeader
				status = http.StatusGatewayTimeout
				msg = "上游响应头超时"
			}
			es := err.Error()
			if strings.Contains(es, "tls:") || strings.Contains(es, "certificate") {
				code = CodeUpstreamTLS
				msg = "上游 TLS 失败"
			}
			WriteError(rw, status, code, msg)
		},
	}
	rp.ServeHTTP(w, r)
}

// CopyBidirectional copies until EOF; used by CONNECT tunnels.
func CopyBidirectional(a, b net.Conn) {
	done := make(chan struct{}, 2)
	go func() {
		_, _ = io.Copy(a, b)
		_ = closeWrite(a)
		done <- struct{}{}
	}()
	go func() {
		_, _ = io.Copy(b, a)
		_ = closeWrite(b)
		done <- struct{}{}
	}()
	<-done
	<-done
	_ = a.Close()
	_ = b.Close()
}

func closeWrite(c net.Conn) error {
	type closeWriter interface{ CloseWrite() error }
	if cw, ok := c.(closeWriter); ok {
		return cw.CloseWrite()
	}
	return nil
}

func IdleDeadline(d time.Duration) time.Time {
	if d <= 0 {
		return time.Time{}
	}
	return time.Now().Add(d)
}
