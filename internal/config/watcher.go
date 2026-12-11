package config

import (
	"context"
	"time"

	"github.com/fsnotify/fsnotify"
)

type ChangeEvent struct {
	Path string
	Op   string
}

// WatchDirectory watches dir for writes; debounce coalesces bursts.
func WatchDirectory(ctx context.Context, dir string, debounce time.Duration, out chan<- ChangeEvent) error {
	if debounce <= 0 {
		debounce = 200 * time.Millisecond
	}
	w, err := fsnotify.NewWatcher()
	if err != nil {
		return err
	}
	if err := w.Add(dir); err != nil {
		_ = w.Close()
		return err
	}
	go func() {
		defer w.Close()
		var timer *time.Timer
		var pending *ChangeEvent
		for {
			select {
			case <-ctx.Done():
				return
			case ev, ok := <-w.Events:
				if !ok {
					return
				}
				if ev.Op&(fsnotify.Write|fsnotify.Create|fsnotify.Rename) == 0 {
					continue
				}
				ce := ChangeEvent{Path: ev.Name, Op: ev.Op.String()}
				pending = &ce
				if timer != nil {
					timer.Stop()
				}
				timer = time.AfterFunc(debounce, func() {
					if pending != nil {
						select {
						case out <- *pending:
						case <-ctx.Done():
						}
					}
				})
			case <-w.Errors:
				// surface via log in coordinator; keep watching
			}
		}
	}()
	return nil
}
