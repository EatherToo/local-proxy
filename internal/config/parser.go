package config

import (
	"strings"
	"unicode/utf8"
)

const (
	MaxConfigBytes = 1 << 20 // 1MiB
	MaxRulesPerMode = 5000
	MaxLineBytes   = 8 << 10 // 8KiB
)

type Mode string

const (
	ModeA Mode = "a"
	ModeB Mode = "b"
)

// RawRule is one parsed non-comment line before normalization.
type RawRule struct {
	Line       int
	BackendRaw string
	EntryRaw   string
	BackendCol int // 1-based code point start of backend token
	EntryCol   int
	RawLine    string
}

type ParseResult struct {
	Rules        []RawRule
	Diagnostics  []Diagnostic
	LineCount    int
	EffectiveN   int
}

// ParseRules splits rules text. No network access.
func ParseRules(mode Mode, text string) ParseResult {
	var out ParseResult
	if len(text) > MaxConfigBytes {
		out.Diagnostics = append(out.Diagnostics, Diagnostic{
			Mode: string(mode), Line: 1, ColumnStart: 1, ColumnEnd: 2,
			Severity: SeverityError, Code: "config_too_large",
			Message: "配置超过 1MiB 上限",
		})
		return out
	}
	text = strings.TrimPrefix(text, "\ufeff")
	text = strings.ReplaceAll(text, "\r\n", "\n")
	text = strings.ReplaceAll(text, "\r", "\n")
	lines := strings.Split(text, "\n")
	out.LineCount = len(lines)
	for i, line := range lines {
		lineNo := i + 1
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		if strings.HasPrefix(trimmed, "#") {
			continue
		}
		if len(line) > MaxLineBytes {
			out.Diagnostics = append(out.Diagnostics, Diagnostic{
				Mode: string(mode), Line: lineNo, ColumnStart: 1, ColumnEnd: codePoints(line) + 1,
				Severity: SeverityError, Code: "line_too_long",
				Message: "单行超过 8KiB",
			})
			continue
		}
		backend, entry, bCol, eCol, ok, diag := splitTwoTokens(string(mode), lineNo, line)
		if !ok {
			out.Diagnostics = append(out.Diagnostics, diag)
			continue
		}
		out.Rules = append(out.Rules, RawRule{
			Line: lineNo, BackendRaw: backend, EntryRaw: entry,
			BackendCol: bCol, EntryCol: eCol, RawLine: line,
		})
	}
	out.EffectiveN = len(out.Rules)
	if out.EffectiveN > MaxRulesPerMode {
		out.Diagnostics = append(out.Diagnostics, Diagnostic{
			Mode: string(mode), Line: 1, ColumnStart: 1, ColumnEnd: 2,
			Severity: SeverityError, Code: "too_many_rules",
			Message: "每模式最多 5000 条规则",
		})
	}
	return out
}

func splitTwoTokens(mode string, lineNo int, line string) (backend, entry string, bCol, eCol int, ok bool, diag Diagnostic) {
	type span struct {
		start, end int // byte indices
		colStart   int // 1-based code point
	}
	var toks []span
	col := 1
	i := 0
	for i < len(line) {
		r, size := utf8.DecodeRuneInString(line[i:])
		if r == ' ' || r == '\t' {
			col++
			i += size
			continue
		}
		start := i
		colStart := col
		for i < len(line) {
			r2, size2 := utf8.DecodeRuneInString(line[i:])
			if r2 == ' ' || r2 == '\t' {
				break
			}
			col++
			i += size2
		}
		toks = append(toks, span{start: start, end: i, colStart: colStart})
		if len(toks) > 2 {
			break
		}
	}
	if len(toks) != 2 {
		diag = Diagnostic{
			Mode: mode, Line: lineNo, ColumnStart: 1, ColumnEnd: codePoints(line) + 1,
			Severity: SeverityError, Code: "invalid_rule_line",
			Message: "每行需要恰好两个字段：后端 入口",
		}
		return "", "", 0, 0, false, diag
	}
	backend = line[toks[0].start:toks[0].end]
	entry = line[toks[1].start:toks[1].end]
	return backend, entry, toks[0].colStart, toks[1].colStart, true, Diagnostic{}
}

func codePoints(s string) int {
	return utf8.RuneCountInString(s)
}
