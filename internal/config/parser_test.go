package config

import (
	"strings"
	"testing"
)

func TestParseRules_EmptyCommentCRLF(t *testing.T) {
	text := "# comment\r\n\r\nhttps://a.com:443  https://entry.example.com\r\n"
	r := ParseRules(ModeA, text)
	if len(r.Rules) != 1 {
		t.Fatalf("rules=%d diags=%v", len(r.Rules), r.Diagnostics)
	}
	if r.Rules[0].Line != 3 {
		t.Fatalf("line=%d", r.Rules[0].Line)
	}
	if r.Rules[0].BackendRaw != "https://a.com:443" {
		t.Fatalf("backend=%q", r.Rules[0].BackendRaw)
	}
}

func TestParseRules_TabSeparated(t *testing.T) {
	r := ParseRules(ModeB, "http://x:80\t127.0.0.1:7890/openai\n")
	if len(r.Rules) != 1 {
		t.Fatalf("got %v", r)
	}
}

func TestParseRules_ThreeTokensError(t *testing.T) {
	r := ParseRules(ModeA, "a b c\n")
	if len(r.Diagnostics) == 0 || r.Diagnostics[0].Code != "invalid_rule_line" {
		t.Fatalf("expected invalid_rule_line: %+v", r.Diagnostics)
	}
}

func TestParseRules_UnicodeColumns(t *testing.T) {
	// "后端" is 2 code points then space then tokens — use ASCII for stable col
	line := "https://a.com  https://b.com"
	r := ParseRules(ModeA, line)
	if len(r.Rules) != 1 {
		t.Fatal(r.Diagnostics)
	}
	if r.Rules[0].BackendCol != 1 {
		t.Fatalf("backend col %d", r.Rules[0].BackendCol)
	}
	if r.Rules[0].EntryCol != 16 {
		t.Fatalf("entry col %d", r.Rules[0].EntryCol)
	}
}

func TestParseRules_BOM(t *testing.T) {
	r := ParseRules(ModeA, "\ufeffhttps://a.com  https://b.com\n")
	if len(r.Rules) != 1 {
		t.Fatal(r)
	}
}

func TestParseRules_TooMany(t *testing.T) {
	var b strings.Builder
	for i := 0; i < MaxRulesPerMode+1; i++ {
		b.WriteString("https://a.com  https://e.example.com\n")
	}
	r := ParseRules(ModeA, b.String())
	found := false
	for _, d := range r.Diagnostics {
		if d.Code == "too_many_rules" {
			found = true
		}
	}
	if !found {
		t.Fatal("expected too_many_rules")
	}
}
