package sysproxy

import (
	"context"
	"fmt"
	"sync"
)

// FakeAdapter simulates OS proxy settings for crash-window tests.
type FakeAdapter struct {
	mu     sync.Mutex
	values Snapshot
	failOn string // step key to fail
}

func NewFakeAdapter(initial Snapshot) *FakeAdapter {
	if initial == nil {
		initial = Snapshot{}
	}
	cp := Snapshot{}
	for k, v := range initial {
		cp[k] = v
	}
	return &FakeAdapter{values: cp}
}

func (f *FakeAdapter) ProbeRecovery(ctx context.Context) (Capability, error) {
	return Capability{CanSnapshot: true, CanApply: true, CanRestore: true}, nil
}

func (f *FakeAdapter) Snapshot(ctx context.Context, scope string) (Snapshot, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	out := Snapshot{}
	for k, v := range f.values {
		out[k] = v
	}
	return out, nil
}

func (f *FakeAdapter) BuildPlan(before Snapshot, ep Endpoint) (Plan, error) {
	return Plan{
		Scope: "user",
		Steps: []Step{
			{Key: "ProxyEnable", Value: TypedValue{Present: true, Type: "int", Raw: "1"}},
			{Key: "ProxyServer", Value: TypedValue{Present: true, Type: "string", Raw: fmt.Sprintf("http=%s:%d;https=%s:%d", ep.Host, ep.Port, ep.Host, ep.Port)}},
		},
	}, nil
}

func (f *FakeAdapter) ReadOwned(ctx context.Context, plan Plan) (Observed, error) {
	snap, err := f.Snapshot(ctx, plan.Scope)
	return Observed{Values: snap}, err
}

func (f *FakeAdapter) ApplyStep(ctx context.Context, step Step) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.failOn != "" && f.failOn == step.Key {
		return fmt.Errorf("injected failure")
	}
	f.values[step.Key] = step.Value
	return nil
}

func (f *FakeAdapter) RestoreOwned(ctx context.Context, journal *Journal) (RestoreResult, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for k, v := range journal.Before {
		f.values[k] = v
	}
	// remove keys that were not in before
	for _, step := range journal.Plan.Steps {
		if _, ok := journal.Before[step.Key]; !ok {
			delete(f.values, step.Key)
		}
	}
	return RestoreResult{Status: RestoreRestored}, nil
}

func (f *FakeAdapter) Watch(ctx context.Context) (<-chan Change, error) {
	ch := make(chan Change)
	go func() {
		<-ctx.Done()
		close(ch)
	}()
	return ch, nil
}

func (f *FakeAdapter) Get(key string) (TypedValue, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	v, ok := f.values[key]
	return v, ok
}
