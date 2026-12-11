package logx

import (
	"strings"
	"testing"
)

func TestRedactAuthorization(t *testing.T) {
	s := Redact(`Authorization: Bearer secret-token-value`)
	if strings.Contains(s, "secret-token-value") {
		t.Fatalf("not redacted: %s", s)
	}
	s2 := Redact(`authorization="abc123"`)
	if strings.Contains(s2, "abc123") {
		t.Fatalf("not redacted: %s", s2)
	}
}
