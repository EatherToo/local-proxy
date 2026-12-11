package logx

import (
	"sync"
	"time"
)

type Level string

const (
	Debug Level = "debug"
	Info  Level = "info"
	Warn  Level = "warn"
	Error Level = "error"
)

type Entry struct {
	ID      uint64 `json:"id"`
	Time    string `json:"time"`
	Level   Level  `json:"level"`
	Message string `json:"message"`
}

type Ring struct {
	mu         sync.Mutex
	items      []Entry
	max        int
	next       uint64
	generation uint64
}

func NewRing(max int) *Ring {
	if max <= 0 {
		max = 1000
	}
	return &Ring{max: max}
}

func (r *Ring) Append(level Level, msg string) Entry {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.next++
	e := Entry{
		ID: r.next, Time: time.Now().UTC().Format(time.RFC3339),
		Level: level, Message: Redact(msg),
	}
	r.items = append(r.items, e)
	if len(r.items) > r.max {
		r.items = r.items[len(r.items)-r.max:]
	}
	return e
}

func (r *Ring) List(limit int) []Entry {
	r.mu.Lock()
	defer r.mu.Unlock()
	if limit <= 0 || limit > len(r.items) {
		limit = len(r.items)
	}
	out := make([]Entry, limit)
	copy(out, r.items[len(r.items)-limit:])
	return out
}

func (r *Ring) Clear() uint64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.items = nil
	r.generation++
	return r.generation
}

func (r *Ring) Generation() uint64 {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.generation
}
