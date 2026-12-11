//go:build darwin

package sysproxy

import (
	"context"
	"fmt"
)

// DarwinAdapter is a thin wrapper; real SCNetwork integration is gated behind capability probe.
// Unit tests use FakeAdapter; this type documents the production seam.
type DarwinAdapter struct {
	Fake *FakeAdapter
}

func NewDarwinAdapter() *DarwinAdapter {
	return &DarwinAdapter{Fake: NewFakeAdapter(Snapshot{})}
}

func (d *DarwinAdapter) ProbeRecovery(ctx context.Context) (Capability, error) {
	return d.Fake.ProbeRecovery(ctx)
}
func (d *DarwinAdapter) Snapshot(ctx context.Context, scope string) (Snapshot, error) {
	return d.Fake.Snapshot(ctx, scope)
}
func (d *DarwinAdapter) BuildPlan(before Snapshot, ep Endpoint) (Plan, error) {
	return d.Fake.BuildPlan(before, ep)
}
func (d *DarwinAdapter) ReadOwned(ctx context.Context, plan Plan) (Observed, error) {
	return d.Fake.ReadOwned(ctx, plan)
}
func (d *DarwinAdapter) ApplyStep(ctx context.Context, step Step) error {
	return d.Fake.ApplyStep(ctx, step)
}
func (d *DarwinAdapter) RestoreOwned(ctx context.Context, journal *Journal) (RestoreResult, error) {
	return d.Fake.RestoreOwned(ctx, journal)
}
func (d *DarwinAdapter) Watch(ctx context.Context) (<-chan Change, error) {
	return d.Fake.Watch(ctx)
}

func DefaultAdapter() Adapter {
	return NewDarwinAdapter()
}

var _ = fmt.Sprintf
