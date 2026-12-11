package router

import (
	"net"
	"strconv"
	"strings"

	"golang.org/x/net/idna"
)

// LookupDomain matches mode A authority (host:port). Exact host:443 only.
func (s *RuntimeSnapshot) LookupDomain(authority string) (Match, bool) {
	if s == nil {
		return Match{}, false
	}
	host, port, err := net.SplitHostPort(authority)
	if err != nil {
		host = authority
		port = "443"
	}
	if port != "443" {
		return Match{}, false
	}
	host = strings.TrimSuffix(host, ".")
	if ascii, err := idna.Lookup.ToASCII(host); err == nil {
		host = strings.ToLower(ascii)
	} else {
		host = strings.ToLower(host)
	}
	key := host + ":443"
	rt, ok := s.A[key]
	if !ok {
		return Match{}, false
	}
	return Match{Route: rt, Revision: s.Revision, UpstreamPath: "/", UpstreamRawPath: "/"}, true
}

func AuthorityPort(authority string) (host string, port int, err error) {
	h, p, err := net.SplitHostPort(authority)
	if err != nil {
		return authority, 443, nil
	}
	pn, err := strconv.Atoi(p)
	return h, pn, err
}
