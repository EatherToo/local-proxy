package cert

import (
	"context"
	"time"
)

type TrustStatus struct {
	State             string    `json:"state"`
	FingerprintSHA256 string    `json:"fingerprint_sha256,omitempty"`
	Subject           string    `json:"subject,omitempty"`
	NotAfter          time.Time `json:"not_after,omitempty"`
	StoreScope        string    `json:"store_scope,omitempty"`
	ReasonCode        string    `json:"reason_code,omitempty"`
}

const (
	TrustNotCreated = "not_created"
	TrustUntrusted  = "untrusted"
	TrustTrusted    = "trusted"
	TrustUnknown    = "unknown"
	TrustError      = "error"
)

type TrustManager interface {
	Status(ctx context.Context, caDER []byte) (TrustStatus, error)
	Install(ctx context.Context, expectedFingerprint string) error
	Uninstall(ctx context.Context, expectedFingerprint string) error
}

// MemoryTrust is used in tests and as a Windows/macOS stub when platform store is unavailable.
type MemoryTrust struct {
	Fingerprints map[string]bool
}

func NewMemoryTrust() *MemoryTrust {
	return &MemoryTrust{Fingerprints: make(map[string]bool)}
}

func (m *MemoryTrust) Status(ctx context.Context, caDER []byte) (TrustStatus, error) {
	_ = ctx
	if len(caDER) == 0 {
		return TrustStatus{State: TrustNotCreated}, nil
	}
	fp := FingerprintSHA256(caDER)
	if m.Fingerprints[fp] {
		return TrustStatus{State: TrustTrusted, FingerprintSHA256: fp, StoreScope: "memory"}, nil
	}
	return TrustStatus{State: TrustUntrusted, FingerprintSHA256: fp, StoreScope: "memory"}, nil
}

func (m *MemoryTrust) Install(ctx context.Context, expectedFingerprint string) error {
	_ = ctx
	m.Fingerprints[expectedFingerprint] = true
	return nil
}

func (m *MemoryTrust) Uninstall(ctx context.Context, expectedFingerprint string) error {
	_ = ctx
	delete(m.Fingerprints, expectedFingerprint)
	return nil
}
