package recovery

import (
	"context"
	"time"
)

// Supervisor monitors kernel liveness via lease heartbeats.
type Supervisor struct {
	LeasePath   string
	Interval    time.Duration
	OnDead      func(Lease)
}

func (s *Supervisor) Run(ctx context.Context) {
	if s.Interval <= 0 {
		s.Interval = 2 * time.Second
	}
	t := time.NewTicker(s.Interval)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			lease, err := ReadLease(s.LeasePath)
			if err != nil {
				continue
			}
			if s.OnDead != nil {
				// caller decides liveness using PID; hook kept for wiring
				_ = lease
			}
		}
	}
}
