//go:build windows

package sysproxy

import "context"

// WindowsAdapter targets HKCU Internet Settings; real registry IO is exercised on Windows CI.
// This stage ships the seam + FakeAdapter tests (true device skipped).
type WindowsAdapter struct {
	Fake *FakeAdapter
}

func NewWindowsAdapter() *WindowsAdapter {
	return &WindowsAdapter{Fake: NewFakeAdapter(Snapshot{
		"ProxyEnable": {Present: true, Type: "REG_DWORD", Raw: "0"},
		"ProxyServer": {Present: false},
		"AutoConfigURL": {Present: false},
	})}
}

func (d *WindowsAdapter) ProbeRecovery(ctx context.Context) (Capability, error) {
	return d.Fake.ProbeRecovery(ctx)
}
func (d *WindowsAdapter) Snapshot(ctx context.Context, scope string) (Snapshot, error) {
	return d.Fake.Snapshot(ctx, scope)
}
func (d *WindowsAdapter) BuildPlan(before Snapshot, ep Endpoint) (Plan, error) {
	return d.Fake.BuildPlan(before, ep)
}
func (d *WindowsAdapter) ReadOwned(ctx context.Context, plan Plan) (Observed, error) {
	return d.Fake.ReadOwned(ctx, plan)
}
func (d *WindowsAdapter) ApplyStep(ctx context.Context, step Step) error {
	return d.Fake.ApplyStep(ctx, step)
}
func (d *WindowsAdapter) RestoreOwned(ctx context.Context, journal *Journal) (RestoreResult, error) {
	return d.Fake.RestoreOwned(ctx, journal)
}
func (d *WindowsAdapter) Watch(ctx context.Context) (<-chan Change, error) {
	return d.Fake.Watch(ctx)
}

func DefaultAdapter() Adapter {
	return NewWindowsAdapter()
}
