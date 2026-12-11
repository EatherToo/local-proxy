package router

import (
	"fmt"
	"net/url"
	"strings"
)

type ComposeResult struct {
	URL         string   `json:"url"`
	Available   bool     `json:"available"`
	Requirements []string `json:"requirements,omitempty"`
}

// ComposeEntry builds a copyable entry URL for an applied rule.
func (s *RuntimeSnapshot) ComposeEntry(ruleID string, expectedRevision uint64, path, query string, modeStopped bool, sysProxyOff bool, caUntrusted bool) (ComposeResult, error) {
	if s == nil {
		return ComposeResult{}, fmt.Errorf("no snapshot")
	}
	if expectedRevision != s.Revision {
		return ComposeResult{}, fmt.Errorf("revision_conflict")
	}
	rt, ok := s.RulesByID[ruleID]
	if !ok {
		return ComposeResult{}, fmt.Errorf("rule_not_found")
	}
	if path == "" {
		path = "/"
	}
	if !strings.HasPrefix(path, "/") {
		return ComposeResult{}, fmt.Errorf("invalid_path")
	}
	var u string
	if rt.Mode == "a" {
		u = "https://" + rt.EntryHost
		if path != "/" {
			u += path
		}
	} else {
		base := fmt.Sprintf("http://127.0.0.1:%d", s.LocalPort)
		if rt.Prefix == "/" {
			u = base + path
		} else if path == "/" {
			u = base + rt.Prefix
		} else {
			u = base + rt.Prefix + path
		}
	}
	if query != "" {
		if strings.HasPrefix(query, "?") {
			u += query
		} else {
			u += "?" + query
		}
	}
	res := ComposeResult{URL: u, Available: true}
	if modeStopped {
		res.Available = false
		res.Requirements = append(res.Requirements, "mode_stopped")
	}
	if rt.Mode == "a" && sysProxyOff {
		res.Available = false
		res.Requirements = append(res.Requirements, "system_proxy_off")
	}
	if rt.Mode == "a" && caUntrusted {
		res.Available = false
		res.Requirements = append(res.Requirements, "ca_untrusted")
	}
	_ = url.URL{}
	return res, nil
}

// RewriteTarget builds upstream URL path+query from match.
func RewriteTarget(m Match, rawQuery string, forceQuery bool) string {
	u := m.Route.Backend
	u.Path = m.UpstreamPath
	u.RawPath = m.UpstreamRawPath
	u.RawQuery = rawQuery
	if forceQuery && rawQuery == "" {
		u.ForceQuery = true
	}
	return u.String()
}
