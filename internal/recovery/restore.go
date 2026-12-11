package recovery

import (
	"context"

	"localproxy.app/localproxy/internal/sysproxy"
)

// RestoreFromJournal reloads and restores a durable proxy transaction.
func RestoreFromJournal(ctx context.Context, journalPath string, adapter sysproxy.Adapter) (sysproxy.RestoreResult, error) {
	j, err := sysproxy.OpenJournal(journalPath)
	if err != nil {
		return sysproxy.RestoreResult{}, err
	}
	if j.Phase == "idle" || j.Phase == "restored" {
		return sysproxy.RestoreResult{Status: sysproxy.RestoreAlready}, nil
	}
	tx := &sysproxy.Transaction{Adapter: adapter, Journal: j}
	return tx.Restore(ctx)
}
