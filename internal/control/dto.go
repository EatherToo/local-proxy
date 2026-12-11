package control

import "localproxy.app/localproxy/internal/config"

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
