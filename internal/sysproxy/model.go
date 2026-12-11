package sysproxy

import "context"

type TypedValue struct {
	Present bool   `json:"present"`
	Type    string `json:"type,omitempty"`
	Raw     string `json:"raw,omitempty"`
}

type Snapshot map[string]TypedValue

type Endpoint struct {
	Host string
	Port int
}

type Step struct {
	Key   string
	Value TypedValue
}

type Plan struct {
	Steps []Step
	Scope string
}

type Observed struct {
	Values Snapshot
}

type RestoreResult struct {
	Status          string   `json:"status"` // restored, already_restored, external_conflict, retryable_failure, unsupported
	IncompleteScopes []string `json:"incomplete_scopes,omitempty"`
}

type Capability struct {
	CanSnapshot bool
	CanApply    bool
	CanRestore  bool
	Reason      string
}

type Change struct {
	Kind string
}

type Adapter interface {
	ProbeRecovery(ctx context.Context) (Capability, error)
	Snapshot(ctx context.Context, scope string) (Snapshot, error)
	BuildPlan(before Snapshot, ep Endpoint) (Plan, error)
	ReadOwned(ctx context.Context, plan Plan) (Observed, error)
	ApplyStep(ctx context.Context, step Step) error
	RestoreOwned(ctx context.Context, journal *Journal) (RestoreResult, error)
	Watch(ctx context.Context) (<-chan Change, error)
}

const (
	RestoreRestored         = "restored"
	RestoreAlready          = "already_restored"
	RestoreExternalConflict = "external_conflict"
	RestoreRetryable        = "retryable_failure"
	RestoreUnsupported      = "unsupported"
)
