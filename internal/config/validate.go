package config

import (
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"
)

// CompiledRule is a validated rule ready for router snapshot.
type CompiledRule struct {
	Line     int
	Backend  NormalizedBackend
	Entry    NormalizedEntry
	Mode     Mode
	InjectCORS bool
}

type ValidationResult struct {
	OK           bool
	Diagnostics  []Diagnostic
	RulesA       []CompiledRule
	RulesB       []CompiledRule
	Overridden   []Diagnostic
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

	pa := ParseRules(ModeA, candidate.ModeA.RulesText)
	pb := ParseRules(ModeB, candidate.ModeB.RulesText)
	vr.Diagnostics = append(vr.Diagnostics, pa.Diagnostics...)
	vr.Diagnostics = append(vr.Diagnostics, pb.Diagnostics...)

	seenA := map[string]int{}
	for _, raw := range pa.Rules {
		be, code, err := NormalizeBackend(raw.BackendRaw)
		if err != nil {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: "a", Line: raw.Line, ColumnStart: raw.BackendCol,
				ColumnEnd: raw.BackendCol + codePoints(raw.BackendRaw),
				Severity: SeverityError, Code: code, Message: err.Error(),
			})
			continue
		}
		en, code, err := NormalizeEntryA(raw.EntryRaw)
		if err != nil {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: "a", Line: raw.Line, ColumnStart: raw.EntryCol,
				ColumnEnd: raw.EntryCol + codePoints(raw.EntryRaw),
				Severity: SeverityError, Code: code, Message: err.Error(),
			})
			continue
		}
		if prev, ok := seenA[en.Key]; ok {
			w := Diagnostic{
				Mode: "a", Line: prev, ColumnStart: 1, ColumnEnd: 2,
				Severity: SeverityWarning, Code: "duplicate_overridden",
				Message: "重复入口被后者覆盖", RelatedLine: raw.Line,
			}
			vr.Diagnostics = append(vr.Diagnostics, w)
			vr.Overridden = append(vr.Overridden, w)
			// remove previous from RulesA
			filtered := vr.RulesA[:0]
			for _, r := range vr.RulesA {
				if r.Entry.Key != en.Key {
					filtered = append(filtered, r)
				}
			}
			vr.RulesA = filtered
		}
		seenA[en.Key] = raw.Line
		vr.RulesA = append(vr.RulesA, CompiledRule{
			Line: raw.Line, Backend: be, Entry: en, Mode: ModeA, InjectCORS: candidate.ModeA.InjectCORS,
		})
	}

	seenB := map[string]int{}
	for _, raw := range pb.Rules {
		be, code, err := NormalizeBackend(raw.BackendRaw)
		if err != nil {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: "b", Line: raw.Line, ColumnStart: raw.BackendCol,
				ColumnEnd: raw.BackendCol + codePoints(raw.BackendRaw),
				Severity: SeverityError, Code: code, Message: err.Error(),
			})
			continue
		}
		en, code, err := NormalizeEntryB(raw.EntryRaw, candidate.ModeB.LocalPort)
		if err != nil {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: "b", Line: raw.Line, ColumnStart: raw.EntryCol,
				ColumnEnd: raw.EntryCol + codePoints(raw.EntryRaw),
				Severity: SeverityError, Code: code, Message: err.Error(),
			})
			continue
		}
		if prev, ok := seenB[en.Key]; ok {
			w := Diagnostic{
				Mode: "b", Line: prev, ColumnStart: 1, ColumnEnd: 2,
				Severity: SeverityWarning, Code: "duplicate_overridden",
				Message: "重复入口被后者覆盖", RelatedLine: raw.Line,
			}
			vr.Diagnostics = append(vr.Diagnostics, w)
			vr.Overridden = append(vr.Overridden, w)
			filtered := vr.RulesB[:0]
			for _, r := range vr.RulesB {
				if r.Entry.Key != en.Key {
					filtered = append(filtered, r)
				}
			}
			vr.RulesB = filtered
		}
		seenB[en.Key] = raw.Line
		vr.RulesB = append(vr.RulesB, CompiledRule{
			Line: raw.Line, Backend: be, Entry: en, Mode: ModeB, InjectCORS: candidate.ModeB.InjectCORS,
		})
	}

	for _, d := range vr.Diagnostics {
		if d.Severity == SeverityError {
			vr.OK = false
			break
		}
	}

	// Static loop detection: backend points at local listeners.
	loopPorts := map[uint16]bool{
		candidate.ModeB.LocalPort:  true,
		candidate.ModeA.ProxyPort: true,
	}
	for _, r := range append(append([]CompiledRule{}, vr.RulesA...), vr.RulesB...) {
		h := r.Backend.URL.Hostname()
		p := r.Backend.URL.Port()
		pn, _ := strconv.Atoi(p)
		if (h == "127.0.0.1" || h == "localhost" || h == "::1") && loopPorts[uint16(pn)] {
			vr.OK = false
			vr.Diagnostics = append(vr.Diagnostics, Diagnostic{
				Mode: string(r.Mode), Line: r.Line, ColumnStart: 1, ColumnEnd: 2,
				Severity: SeverityError, Code: "route_loop",
				Message: "后端指向本应用本地监听端口",
			})
		}
	}
	_ = url.URL{}
	_ = net.IP{}
	_ = strings.Builder{}
	return vr
}
