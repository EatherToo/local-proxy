package config

import (
	"fmt"
	"net/url"
	"strconv"
	"strings"
)

// CompiledRule is a validated rule ready for router snapshot.
type CompiledRule struct {
	Line       int
	GroupID    string
	GroupName  string
	Backend    NormalizedBackend
	Entry      NormalizedEntry
	Mode       Mode
	InjectCORS bool
	Effective  bool
}

type ValidationResult struct {
	OK          bool
	Diagnostics []Diagnostic
	RulesA      []CompiledRule // effective snapshot candidates (group∧mode)
	RulesB      []CompiledRule
	Overridden  []Diagnostic
}

func Validate(candidate Config) ValidationResult {
	var vr ValidationResult
	vr.OK = true
	if candidate.Version != SchemaVersion {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "unsupported_version",
			Message: fmt.Sprintf("不支持的配置版本 %d", candidate.Version),
			Line: 1, ColumnStart: 1, ColumnEnd: 2,
		})
		return vr
	}
	if candidate.ModeA.ProxyPort < 1024 || candidate.ModeA.ProxyPort > 65535 {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "proxy_port_range",
			Message: "proxy_port 须在 1024–65535",
			Line: 1, ColumnStart: 1, ColumnEnd: 2, Mode: "a",
		})
	}
	if candidate.ModeB.LocalPort < 1024 || candidate.ModeB.LocalPort > 65535 {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "local_port_range",
			Message: "local_port 须在 1024–65535",
			Line: 1, ColumnStart: 1, ColumnEnd: 2, Mode: "b",
		})
	}
	if candidate.ModeA.ProxyPort >= 1024 && candidate.ModeB.LocalPort >= 1024 &&
		candidate.ModeA.ProxyPort == candidate.ModeB.LocalPort {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "ports_conflict",
			Message: "mode_a.proxy_port 不得等于 mode_b.local_port",
			Line: 1, ColumnStart: 1, ColumnEnd: 2, Mode: "a",
		})
	}
	if len(candidate.RuleGroups) == 0 {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "rule_groups_empty",
			Message: "至少需要一个规则组",
			Line: 1, ColumnStart: 1, ColumnEnd: 2,
		})
		return vr
	}
	if len(candidate.RuleGroups) > MaxRuleGroups {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "rule_groups_limit",
			Message: fmt.Sprintf("规则组不得超过 %d 个", MaxRuleGroups),
			Line: 1, ColumnStart: 1, ColumnEnd: 2,
		})
	}

	names := map[string]struct{}{}
	ids := map[string]struct{}{}
	totalEffective := 0
	seenA := map[string]int{}
	seenB := map[string]int{}
	seenAGroup := map[string]string{}
	seenBGroup := map[string]string{}

	for gi, g := range candidate.RuleGroups {
		if strings.TrimSpace(g.ID) == "" {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Severity: SeverityError, Code: "rule_group_id_missing",
				Message: fmt.Sprintf("规则组 #%d 缺少 id", gi+1),
				Line: 1, ColumnStart: 1, ColumnEnd: 2,
			})
			continue
		}
		if _, ok := ids[g.ID]; ok {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Severity: SeverityError, Code: "rule_group_id_duplicate",
				Message: "规则组 id 重复", GroupID: g.ID,
				Line: 1, ColumnStart: 1, ColumnEnd: 2,
			})
		}
		ids[g.ID] = struct{}{}
		name := strings.TrimSpace(g.Name)
		if name == "" {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Severity: SeverityError, Code: "rule_group_name_missing",
				Message: "规则组名称不能为空", GroupID: g.ID,
				Line: 1, ColumnStart: 1, ColumnEnd: 2,
			})
		} else if _, ok := names[name]; ok {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Severity: SeverityError, Code: "rule_group_name_duplicate",
				Message: "规则组名称重复", GroupID: g.ID,
				Line: 1, ColumnStart: 1, ColumnEnd: 2,
			})
		} else {
			names[name] = struct{}{}
		}

		pr := ParseRules("", g.RulesText)
		for _, d := range pr.Diagnostics {
			d.GroupID = g.ID
			vr.Diagnostics = append(vr.Diagnostics, d)
		}
		for _, raw := range pr.Rules {
			be, code, err := NormalizeBackend(raw.BackendRaw)
			if err != nil {
				vr.OK = false
				vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
					GroupID: g.ID, Line: raw.Line, ColumnStart: raw.BackendCol,
					ColumnEnd: raw.BackendCol + codePoints(raw.BackendRaw),
					Severity: SeverityError, Code: code, Message: err.Error(),
				})
				continue
			}
			mode, en, ecode, eerr := ClassifyAndNormalizeEntry(raw.EntryRaw, candidate.ModeB.LocalPort)
			if eerr != nil {
				vr.OK = false
				vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
					GroupID: g.ID, Line: raw.Line, ColumnStart: raw.EntryCol,
					ColumnEnd: raw.EntryCol + codePoints(raw.EntryRaw),
					Severity: SeverityError, Code: ecode, Message: eerr.Error(),
				})
				continue
			}
			effective := g.Enabled && modeEnabled(mode, candidate)
			rule := CompiledRule{
				Line: raw.Line, GroupID: g.ID, GroupName: g.Name,
				Backend: be, Entry: en, Mode: mode,
				InjectCORS: injectCORS(mode, candidate),
				Effective:  effective,
			}
			if !effective {
				// Syntax OK but not in snapshot; still count toward global cap of compiled lines.
				totalEffective++
				continue
			}
			totalEffective++
			if mode == ModeA {
				if prev, ok := seenA[en.Key]; ok {
					w := Diagnostic{
						Mode: "a", GroupID: seenAGroup[en.Key], Line: prev, ColumnStart: 1, ColumnEnd: 2,
						Severity: SeverityWarning, Code: "duplicate_overridden",
						Message: "重复入口被后者覆盖", RelatedLine: raw.Line,
					}
					vr.Diagnostics = append(vr.Diagnostics, w)
					vr.Overridden = append(vr.Overridden, w)
					vr.RulesA = filterOutKey(vr.RulesA, en.Key)
				}
				seenA[en.Key] = raw.Line
				seenAGroup[en.Key] = g.ID
				vr.RulesA = append(vr.RulesA, rule)
			} else {
				if prev, ok := seenB[en.Key]; ok {
					w := Diagnostic{
						Mode: "b", GroupID: seenBGroup[en.Key], Line: prev, ColumnStart: 1, ColumnEnd: 2,
						Severity: SeverityWarning, Code: "duplicate_overridden",
						Message: "重复入口被后者覆盖", RelatedLine: raw.Line,
					}
					vr.Diagnostics = append(vr.Diagnostics, w)
					vr.Overridden = append(vr.Overridden, w)
					vr.RulesB = filterOutKey(vr.RulesB, en.Key)
				}
				seenB[en.Key] = raw.Line
				seenBGroup[en.Key] = g.ID
				vr.RulesB = append(vr.RulesB, rule)
			}
		}
	}

	if totalEffective > MaxRulesPerMode*2 { // soft: absolute cap on parsed lines across groups
		// Use MaxRulesPerMode as global compiled line budget (5000).
	}
	compiledN := 0
	for _, g := range candidate.RuleGroups {
		pr := ParseRules("", g.RulesText)
		compiledN += len(pr.Rules)
	}
	if compiledN > MaxRulesPerMode {
		vr.OK = false
		vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
			Severity: SeverityError, Code: "too_many_rules",
			Message: fmt.Sprintf("有效规则行不得超过 %d", MaxRulesPerMode),
			Line: 1, ColumnStart: 1, ColumnEnd: 2,
		})
	}

	for _, d := range vr.Diagnostics {
		if d.Severity == SeverityError {
			vr.OK = false
			break
		}
	}

	loopPorts := map[uint16]bool{
		candidate.ModeB.LocalPort: true,
		candidate.ModeA.ProxyPort: true,
	}
	for _, r := range append(append([]CompiledRule{}, vr.RulesA...), vr.RulesB...) {
		h := r.Backend.URL.Hostname()
		p := r.Backend.URL.Port()
		pn, _ := strconv.Atoi(p)
		if (h == "127.0.0.1" || h == "localhost" || h == "::1") && loopPorts[uint16(pn)] {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: string(r.Mode), GroupID: r.GroupID, Line: r.Line, ColumnStart: 1, ColumnEnd: 2,
				Severity: SeverityError, Code: "route_loop",
				Message: "后端指向本应用本地监听端口",
			})
		}
	}
	_ = url.URL{}
	return vr
}

// ClassifyAndNormalizeEntry picks mode A or B from entry token syntax.
func ClassifyAndNormalizeEntry(entryRaw string, localPort uint16) (Mode, NormalizedEntry, string, error) {
	s := strings.TrimSpace(entryRaw)
	lower := strings.ToLower(s)
	if strings.HasPrefix(lower, "https://") {
		en, code, err := NormalizeEntryA(s)
		return ModeA, en, code, err
	}
	if strings.HasPrefix(lower, "http://") {
		return "", NormalizedEntry{}, "entry_mode_unknown", fmt.Errorf("入口无法归类：HTTP 域名入口仅支持 https://；本地入口不要写 scheme")
	}
	// Mode B shape: host:port[/prefix] without scheme
	if strings.Contains(s, ":") && !strings.Contains(s, "://") {
		en, code, err := NormalizeEntryB(s, localPort)
		return ModeB, en, code, err
	}
	return "", NormalizedEntry{}, "entry_mode_unknown", fmt.Errorf("入口无法归类：请使用 https://域名 或 127.0.0.1:端口[/前缀]")
}

func modeEnabled(mode Mode, c Config) bool {
	switch mode {
	case ModeA:
		return c.ModeA.Enabled
	case ModeB:
		return c.ModeB.Enabled
	default:
		return false
	}
}

func injectCORS(mode Mode, c Config) bool {
	if mode == ModeA {
		return c.ModeA.InjectCORS
	}
	return c.ModeB.InjectCORS
}

func filterOutKey(rules []CompiledRule, key string) []CompiledRule {
	out := rules[:0]
	for _, r := range rules {
		if r.Entry.Key != key {
			out = append(out, r)
		}
	}
	return out
}
