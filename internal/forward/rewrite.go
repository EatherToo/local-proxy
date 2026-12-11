package forward

import (
	"net/http"
	"strings"

	"localproxy.app/localproxy/internal/router"
)

var hopHeaders = []string{
	"Connection", "Keep-Alive", "Proxy-Authenticate", "Proxy-Authorization",
	"Proxy-Connection", "Te", "Trailer", "Transfer-Encoding", "Upgrade",
	"X-Forwarded-For", "X-Forwarded-Host", "X-Forwarded-Proto", "Forwarded",
}

func StripHopHeaders(h http.Header) {
	if c := h.Get("Connection"); c != "" {
		for _, f := range strings.Split(c, ",") {
			if f = strings.TrimSpace(f); f != "" {
				h.Del(f)
			}
		}
	}
	for _, k := range hopHeaders {
		h.Del(k)
	}
}

func ApplyRequestRewrite(out *http.Request, m router.Match, in *http.Request) {
	u := m.Route.Backend
	u.Path = m.UpstreamPath
	u.RawPath = m.UpstreamRawPath
	u.RawQuery = in.URL.RawQuery
	u.ForceQuery = in.URL.ForceQuery
	out.URL = &u
	out.Host = u.Host
	out.RequestURI = ""
	StripHopHeaders(out.Header)
}

func IsUpgrade(r *http.Request) bool {
	return strings.EqualFold(r.Header.Get("Upgrade"), "websocket") ||
		strings.Contains(strings.ToLower(r.Header.Get("Connection")), "upgrade") && r.Header.Get("Upgrade") != ""
}
