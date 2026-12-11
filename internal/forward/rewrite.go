package forward

import (
	"net/http"
	"net/url"
	"strings"

	"flashproxy.app/flashproxy/internal/router"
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

// RewriteModeBRedirect keeps a same-site backend redirect on the local entry
// and stops the browser from pinning a 301 to 127.0.0.1 after the rule changes.
func RewriteModeBRedirect(resp *http.Response, m router.Match, in *http.Request) {
	if m.Route.Mode != "b" || resp == nil || in == nil {
		return
	}
	resp.Header.Del("Strict-Transport-Security")
	switch resp.StatusCode {
	case http.StatusMovedPermanently, http.StatusPermanentRedirect:
		resp.StatusCode = http.StatusFound
		resp.Status = "302 Found"
	case http.StatusFound, http.StatusSeeOther, http.StatusTemporaryRedirect:
	default:
		return
	}
	if loc := resp.Header.Get("Location"); loc != "" {
		if rewritten, ok := rewriteSameSiteLocation(loc, m, in.Host); ok {
			resp.Header.Set("Location", rewritten)
		}
	}
	resp.Header.Set("Cache-Control", "no-store")
	resp.Header.Del("Expires")
}

func rewriteSameSiteLocation(loc string, m router.Match, inHost string) (string, bool) {
	u, err := url.Parse(loc)
	if err != nil || u.Host == "" || inHost == "" {
		return loc, false
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return loc, false
	}
	if !sameSite(u.Hostname(), m.Route.Backend.Hostname()) {
		return loc, false
	}
	path := u.Path
	if path == "" {
		path = "/"
	}
	prefix := m.Route.Prefix
	if prefix != "" && prefix != "/" {
		if path == "/" {
			path = prefix
		} else {
			path = strings.TrimRight(prefix, "/") + path
		}
	}
	return (&url.URL{Scheme: "http", Host: inHost, Path: path, RawQuery: u.RawQuery}).String(), true
}

func sameSite(a, b string) bool {
	a, b = stripWWW(a), stripWWW(b)
	return a != "" && a == b
}

func stripWWW(host string) string {
	host = strings.ToLower(strings.TrimSuffix(host, "."))
	return strings.TrimPrefix(host, "www.")
}

func IsUpgrade(r *http.Request) bool {
	return strings.EqualFold(r.Header.Get("Upgrade"), "websocket") ||
		strings.Contains(strings.ToLower(r.Header.Get("Connection")), "upgrade") && r.Header.Get("Upgrade") != ""
}
