package control

import (
	"localproxy.app/localproxy/internal/config"
	"localproxy.app/localproxy/internal/router"
)

type Envelope struct {
	Data      any    `json:"data,omitempty"`
	Error     *APIError `json:"error,omitempty"`
	RequestID string `json:"request_id"`
}

type APIError struct {
	Code    string `json:"code"`
	Message string `json:"message"`
	Details any    `json:"details,omitempty"`
}

type HealthData struct {
	ProtocolVersion int    `json:"protocol_version"`
	KernelVersion   string `json:"kernel_version"`
	InstanceID      string `json:"instance_id"`
	StartedAt       string `json:"started_at"`
}

type ValidateRequest struct {
	BaseRevision uint64        `json:"base_revision"`
	DraftID      string        `json:"draft_id"`
	Candidate    config.Config `json:"candidate"`
}

// RulePreview matches 技术方案/07 validate preview rows.
type RulePreview struct {
	RuleID     string `json:"rule_id"`
	Mode       string `json:"mode"`
	SourceLine int    `json:"source_line"`
	EntryURL   string `json:"entry_url"`
	BackendURL string `json:"backend_url"`
	Prefix     string `json:"prefix"`
	Effective  bool   `json:"effective"`
}

// OverriddenRule matches 技术方案/07 overridden rows (not raw diagnostics).
type OverriddenRule struct {
	Mode       string `json:"mode"`
	SourceLine int    `json:"source_line"`
	WinnerLine int    `json:"winner_line"`
}

func buildValidatePreview(vr config.ValidationResult) []RulePreview {
	out := make([]RulePreview, 0, len(vr.RulesA)+len(vr.RulesB))
	for _, r := range vr.RulesA {
		out = append(out, rulePreviewFrom(r))
	}
	for _, r := range vr.RulesB {
		out = append(out, rulePreviewFrom(r))
	}
	return out
}

func rulePreviewFrom(r config.CompiledRule) RulePreview {
	return RulePreview{
		RuleID:     router.RuleID(string(r.Mode), r.Entry.Key),
		Mode:       string(r.Mode),
		SourceLine: r.Line,
		EntryURL:   r.Entry.Display,
		BackendURL: r.Backend.Display,
		Prefix:     r.Entry.Prefix,
		Effective:  true,
	}
}

func buildValidateOverridden(vr config.ValidationResult) []OverriddenRule {
	out := make([]OverriddenRule, 0, len(vr.Overridden))
	for _, d := range vr.Overridden {
		out = append(out, OverriddenRule{
			Mode:       d.Mode,
			SourceLine: d.Line,
			WinnerLine: d.RelatedLine,
		})
	}
	return out
}

type ApplyRequest struct {
	BaseRevision uint64        `json:"base_revision"`
	Candidate    config.Config `json:"candidate"`
}

type ModeActionRequest struct {
	BaseRevision uint64 `json:"base_revision"`
}

type ComposeRequest struct {
	RuleID         string `json:"rule_id"`
	ConfigRevision uint64 `json:"config_revision"`
	Path           string `json:"path"`
	Query          string `json:"query"`
}

type CertActionRequest struct {
	ExpectedFingerprint string `json:"expected_fingerprint"`
	Format              string `json:"format,omitempty"`
}
