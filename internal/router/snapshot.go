package router

import (
	"net/url"
	"sync/atomic"

	"localproxy.app/localproxy/internal/config"
)

type Route struct {
	ID         string
	Mode       string
	SourceLine int
	EntryHost  string
	Prefix     string
	Backend    url.URL
	InjectCORS bool
}

type Match struct {
	Route           Route
	Revision        uint64
	UpstreamPath    string
	UpstreamRawPath string
}

type RuntimeSnapshot struct {
	Revision  uint64
	A         map[string]Route // host:443
	B         *PrefixIndex
	LocalPort uint16
	RulesByID map[string]Route
}

type Publisher struct {
	ptr atomic.Pointer[RuntimeSnapshot]
}

func (p *Publisher) Publish(s *RuntimeSnapshot) {
	p.ptr.Store(s)
}

func (p *Publisher) Load() *RuntimeSnapshot {
	return p.ptr.Load()
}

func Build(revision uint64, localPort uint16, rulesA, rulesB []config.CompiledRule) *RuntimeSnapshot {
	s := &RuntimeSnapshot{
		Revision:  revision,
		A:         make(map[string]Route),
		B:         NewPrefixIndex(),
		LocalPort: localPort,
		RulesByID: make(map[string]Route),
	}
	for _, r := range rulesA {
		rt := toRoute(r)
		key := r.Entry.Host + ":443"
		s.A[key] = rt
		s.RulesByID[rt.ID] = rt
	}
	for _, r := range rulesB {
		rt := toRoute(r)
		s.B.Add(r.Entry.Prefix, rt)
		s.RulesByID[rt.ID] = rt
	}
	return s
}

func toRoute(r config.CompiledRule) Route {
	id := RuleID(string(r.Mode), r.Entry.Key)
	return Route{
		ID: id, Mode: string(r.Mode), SourceLine: r.Line,
		EntryHost: r.Entry.Host, Prefix: r.Entry.Prefix,
		Backend: r.Backend.URL, InjectCORS: r.InjectCORS,
	}
}
