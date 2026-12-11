package logx

import (
	"sync"
	"time"
)

type RequestPhase string

const (
	PhaseStarted   RequestPhase = "started"
	PhaseHeaders   RequestPhase = "headers"
	PhaseCompleted RequestPhase = "completed"
	PhaseCancelled RequestPhase = "cancelled"
	PhaseFailed    RequestPhase = "failed"
)

type RequestMeta struct {
	RequestID      string       `json:"request_id"`
	Time           string       `json:"time"`
	Mode           string       `json:"mode"`
	Method         string       `json:"method"`
	EntryHost      string       `json:"entry_host"`
	PathDisplay    string       `json:"path_display"`
	BackendHost    string       `json:"backend_host"`
	Status         int          `json:"status"`
	Phase          RequestPhase `json:"phase"`
	Streaming      bool         `json:"streaming"`
	DurationMS     int64        `json:"duration_ms"`
	BytesIn        int64        `json:"bytes_in"`
	BytesOut       int64        `json:"bytes_out"`
	ConfigRevision uint64       `json:"config_revision"`
}

type RequestRing struct {
	mu    sync.Mutex
	items []RequestMeta
	max   int
}

func NewRequestRing(max int) *RequestRing {
	if max <= 0 {
		max = 200
	}
	return &RequestRing{max: max}
}

func (r *RequestRing) Upsert(m RequestMeta) {
	if m.Time == "" {
		m.Time = time.Now().UTC().Format(time.RFC3339)
	}
	if len(m.PathDisplay) > 200 {
		m.PathDisplay = m.PathDisplay[:200]
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	for i := range r.items {
		if r.items[i].RequestID == m.RequestID {
			r.items[i] = m
			return
		}
	}
	r.items = append(r.items, m)
	if len(r.items) > r.max {
		r.items = r.items[len(r.items)-r.max:]
	}
}

func (r *RequestRing) List(limit int) []RequestMeta {
	r.mu.Lock()
	defer r.mu.Unlock()
	if limit <= 0 || limit > len(r.items) {
		limit = len(r.items)
	}
	out := make([]RequestMeta, limit)
	copy(out, r.items[len(r.items)-limit:])
	return out
}
