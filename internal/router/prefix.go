package router

import (
	"fmt"
	"strings"
)

// PrefixIndex longest-prefix matches path segments.
type PrefixIndex struct {
	exact map[string]Route // normalized prefix -> route
}

func NewPrefixIndex() *PrefixIndex {
	return &PrefixIndex{exact: make(map[string]Route)}
}

func (p *PrefixIndex) Add(prefix string, r Route) {
	p.exact[prefix] = r
}

func (s *RuntimeSnapshot) LookupLocal(port uint16, escapedPath string) (Match, error) {
	if s == nil {
		return Match{}, fmt.Errorf("no snapshot")
	}
	if port != s.LocalPort {
		return Match{}, fmt.Errorf("port mismatch")
	}
	path, err := validatePath(escapedPath)
	if err != nil {
		return Match{}, err
	}
	bestPrefix := ""
	var best Route
	found := false
	for prefix, rt := range s.B.exact {
		if prefixMatch(path, prefix) {
			if !found || len(prefix) > len(bestPrefix) || (len(prefix) == len(bestPrefix) && prefix > bestPrefix) {
				bestPrefix = prefix
				best = rt
				found = true
			}
		}
	}
	if !found {
		return Match{}, fmt.Errorf("not_found")
	}
	upPath, upRaw := stripPrefix(path, bestPrefix)
	return Match{Route: best, Revision: s.Revision, UpstreamPath: upPath, UpstreamRawPath: upRaw}, nil
}

func prefixMatch(path, prefix string) bool {
	if prefix == "/" {
		return true
	}
	if path == prefix {
		return true
	}
	return strings.HasPrefix(path, prefix+"/")
}

func stripPrefix(path, prefix string) (string, string) {
	if prefix == "/" {
		if path == "" {
			return "/", "/"
		}
		return path, path
	}
	rest := strings.TrimPrefix(path, prefix)
	if rest == "" {
		return "/", "/"
	}
	return rest, rest
}

func validatePath(p string) (string, error) {
	if p == "" {
		p = "/"
	}
	if !strings.HasPrefix(p, "/") {
		return "", fmt.Errorf("ambiguous_path")
	}
	if strings.Contains(p, "#") || strings.Contains(p, "\\") {
		return "", fmt.Errorf("ambiguous_path")
	}
	if strings.Contains(p, "//") {
		return "", fmt.Errorf("ambiguous_path")
	}
	lower := strings.ToLower(p)
	if strings.Contains(lower, "%2f") {
		return "", fmt.Errorf("ambiguous_path")
	}
	for _, seg := range strings.Split(p, "/") {
		if seg == "." || seg == ".." {
			return "", fmt.Errorf("ambiguous_path")
		}
	}
	for i := 0; i < len(p); i++ {
		if p[i] < 0x20 {
			return "", fmt.Errorf("ambiguous_path")
		}
		if p[i] == '%' {
			if i+2 >= len(p) {
				return "", fmt.Errorf("ambiguous_path")
			}
			if !isHex(p[i+1]) || !isHex(p[i+2]) {
				return "", fmt.Errorf("ambiguous_path")
			}
		}
	}
	return p, nil
}

func isHex(c byte) bool {
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}
