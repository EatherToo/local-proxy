package sysproxy

import (
	"context"
	"fmt"
)

type Transaction struct {
	Adapter Adapter
	Journal *Journal
}

func (t *Transaction) Apply(ctx context.Context, ep Endpoint, gen uint64) error {
	cap, err := t.Adapter.ProbeRecovery(ctx)
	if err != nil || !cap.CanApply || !cap.CanRestore {
		return fmt.Errorf("proxy_backup_failed: %v %s", err, cap.Reason)
	}
	before, err := t.Adapter.Snapshot(ctx, "user")
	if err != nil {
		return fmt.Errorf("proxy_backup_failed: %w", err)
	}
	plan, err := t.Adapter.BuildPlan(before, ep)
	if err != nil {
		return err
	}
	if err := t.Journal.Prepare(before, plan, gen); err != nil {
		return err
	}
	for _, step := range plan.Steps {
		if err := t.Journal.StepIntent(step); err != nil {
			return err
		}
		if err := t.Adapter.ApplyStep(ctx, step); err != nil {
			_, _ = t.Adapter.RestoreOwned(ctx, t.Journal)
			_ = t.Journal.MarkRecoveryRequired()
			return fmt.Errorf("proxy_apply_failed: %w", err)
		}
		if err := t.Journal.StepVerified(step); err != nil {
			return err
		}
	}
	return t.Journal.MarkActive()
}

func (t *Transaction) Restore(ctx context.Context) (RestoreResult, error) {
	if err := t.Journal.RestoreIntent(); err != nil {
		return RestoreResult{}, err
	}
	res, err := t.Adapter.RestoreOwned(ctx, t.Journal)
	if err != nil {
		_ = t.Journal.MarkRecoveryRequired()
		return res, err
	}
	if res.Status == RestoreRestored || res.Status == RestoreAlready {
		_ = t.Journal.MarkRestored()
	} else {
		_ = t.Journal.MarkRecoveryRequired()
	}
	return res, nil
}
