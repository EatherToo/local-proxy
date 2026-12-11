package control

import "testing"

func TestRuleUIResumesEventsFromStateCursor(t *testing.T) {
	bus := NewEventBus("instance", 2)
	zero := bus.Cursor()
	first := bus.Publish("state.changed", 1, nil)
	ch, stop, err := bus.Subscribe(zero)
	if err != nil {
		t.Fatalf("snapshot immediately followed by one change must replay: %v", err)
	}
	defer stop()
	if got := <-ch; got.ID != first.ID {
		t.Fatalf("replayed %s, want %s", got.ID, first.ID)
	}
	live, cancel, err := bus.Subscribe(bus.Cursor())
	if err != nil {
		t.Fatalf("current snapshot must subscribe without resync: %v", err)
	}
	defer cancel()
	second := bus.Publish("state.changed", 2, nil)
	if got := <-live; got.ID != second.ID {
		t.Fatalf("live event %s, want %s", got.ID, second.ID)
	}
	bus.Publish("state.changed", 3, nil)
	for _, cursor := range []string{zero, "other:3", "instance:4", "instance:not-a-number", "instance:1:2"} {
		if _, cleanup, err := bus.Subscribe(cursor); err == nil {
			cleanup()
			t.Errorf("expected resync for %q", cursor)
		}
	}
}
