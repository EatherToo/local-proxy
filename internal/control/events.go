package control

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Event struct {
	ID             string `json:"id"`
	InstanceID     string `json:"instance_id"`
	Type           string `json:"type"`
	Time           string `json:"time"`
	ConfigRevision uint64 `json:"config_revision"`
	Data           any    `json:"data"`
}

type EventBus struct {
	mu       sync.Mutex
	seq      uint64
	buf      []Event
	max      int
	subs     map[chan Event]struct{}
	instance string
}

func NewEventBus(instance string, max int) *EventBus {
	if max <= 0 {
		max = 4096
	}
	return &EventBus{instance: instance, max: max, subs: make(map[chan Event]struct{})}
}

func (b *EventBus) Publish(typ string, rev uint64, data any) Event {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.seq++
	e := Event{
		ID:         fmt.Sprintf("%s:%d", b.instance, b.seq),
		InstanceID: b.instance, Type: typ,
		Time:           time.Now().UTC().Format(time.RFC3339),
		ConfigRevision: rev, Data: data,
	}
	b.buf = append(b.buf, e)
	if len(b.buf) > b.max {
		b.buf = b.buf[len(b.buf)-b.max:]
	}
	for ch := range b.subs {
		select {
		case ch <- e:
		default:
			// slow consumer
		}
	}
	return e
}

func (b *EventBus) Cursor() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return fmt.Sprintf("%s:%d", b.instance, b.seq)
}

func (b *EventBus) Subscribe(after string) (<-chan Event, func(), error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	var replay []Event
	if after != "" {
		inst, suffix, ok := strings.Cut(after, ":")
		seq, err := strconv.ParseUint(suffix, 10, 64)
		if !ok || err != nil || inst != b.instance || seq > b.seq || b.seq-seq > uint64(len(b.buf)) {
			return nil, nil, fmt.Errorf("resync_required")
		}
		replay = b.buf[len(b.buf)-int(b.seq-seq):]
	}
	ch := make(chan Event, len(replay)+256)
	for _, e := range replay {
		ch <- e
	}
	b.subs[ch] = struct{}{}
	cancel := func() {
		b.mu.Lock()
		delete(b.subs, ch)
		b.mu.Unlock()
		close(ch)
	}
	return ch, cancel, nil
}

func writeSSE(w http.ResponseWriter, e Event) error {
	flusher, ok := w.(http.Flusher)
	if !ok {
		return fmt.Errorf("no flush")
	}
	data, err := json.Marshal(e)
	if err != nil {
		return err
	}
	_, err = fmt.Fprintf(w, "id: %s\nevent: %s\ndata: %s\n\n", e.ID, e.Type, data)
	if err != nil {
		return err
	}
	flusher.Flush()
	return nil
}
