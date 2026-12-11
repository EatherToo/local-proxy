package logx

import (
	"regexp"
	"strings"
)

var (
	reAuth   = regexp.MustCompile(`(?i)(authorization["']?\s*[:=]\s*)(["']?)[^\s"'&,]+`)
	reBearer = regexp.MustCompile(`(?i)bearer\s+[a-z0-9\-._~+/]+=*`)
	reCookie = regexp.MustCompile(`(?i)(cookie["']?\s*[:=]\s*)([^;\s]+)`)
)

func Redact(s string) string {
	s = reBearer.ReplaceAllString(s, "Bearer ***")
	s = reAuth.ReplaceAllString(s, `${1}${2}***`)
	s = reCookie.ReplaceAllString(s, `${1}***`)
	if strings.Contains(strings.ToLower(s), "private key") {
		return "[redacted]"
	}
	return s
}
