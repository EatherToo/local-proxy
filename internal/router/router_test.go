package router

import (
	"sync"
	"testing"

	"localproxy.app/localproxy/internal/config"
)

func sampleSnapshot(t *testing.T) *RuntimeSnapshot {
	t.Helper()
	c := config.DefaultConfig()
	c.ModeA.Enabled = true
	c.ModeB.Enabled = true
	c.ModeB.LocalPort = 10087
	c.SetSingleGroupRules("" +
		"https://openai.com  https://Custom-API.Example.com\n" +
		"https://openai.com  127.0.0.1:10087/openai\n" +
		"https://baidu.com  127.0.0.1:10087/openai/v1\n" +
		"https://root.example  127.0.0.1:10087\n")
	vr := config.Validate(c)
	if !vr.OK {
		t.Fatalf("%v", vr.Diagnostics)
	}
	return Build(3, 10087, vr.RulesA, vr.RulesB)
}

func TestLookupDomain_CaseIDNA(t *testing.T) {
	s := sampleSnapshot(t)
	m, ok := s.LookupDomain("custom-api.example.com:443")
	if !ok {
		t.Fatal("expected match")
	}
	if m.Route.Backend.Hostname() != "openai.com" {
		t.Fatalf("%s", m.Route.Backend.String())
	}
	_, ok = s.LookupDomain("x.custom-api.example.com:443")
	if ok {
		t.Fatal("no subdomain match")
	}
	_, ok = s.LookupDomain("custom-api.example.com:8443")
	if ok {
		t.Fatal("non-443 should not match A")
	}
}

func TestLookupLocal_LongestPrefix(t *testing.T) {
	s := sampleSnapshot(t)
	m, err := s.LookupLocal(10087, "/openai/v1/chat")
	if err != nil {
		t.Fatal(err)
	}
	if m.Route.Prefix != "/openai/v1" {
		t.Fatalf("prefix=%s", m.Route.Prefix)
	}
	if m.UpstreamPath != "/chat" {
		t.Fatalf("up=%s", m.UpstreamPath)
	}
	m2, err := s.LookupLocal(10087, "/openai")
	if err != nil {
		t.Fatal(err)
	}
	if m2.UpstreamPath != "/" {
		t.Fatalf("up=%s", m2.UpstreamPath)
	}
	m3, err := s.LookupLocal(10087, "/openaix")
	if err != nil {
		t.Fatal(err)
	}
	if m3.Route.Prefix != "/" {
		t.Fatalf("/openaix must not use /openai prefix, got %s", m3.Route.Prefix)
	}
}

func TestValidatePath_Rejects(t *testing.T) {
	for _, p := range []string{"/a/../b", "/a//b", "/a%2Fb", "\\x", "/a#b"} {
		if _, err := validatePath(p); err == nil {
			t.Fatalf("expected reject %q", p)
		}
	}
	if _, err := validatePath("/a%252f"); err != nil {
		t.Fatalf("%%252f should pass (no second decode): %v", err)
	}
}

func TestComposeAndRuleIDStable(t *testing.T) {
	s := sampleSnapshot(t)
	var id string
	for _, r := range s.RulesByID {
		if r.Mode == "b" && r.Prefix == "/openai" {
			id = r.ID
			break
		}
	}
	if id == "" {
		t.Fatal("missing rule")
	}
	res, err := s.ComposeEntry(id, 3, "/v1", "q=1", false, false, false)
	if err != nil || res.URL != "http://127.0.0.1:10087/openai/v1?q=1" {
		t.Fatalf("%v %+v", err, res)
	}
	if RuleID("b", "b:10087:/openai") != id {
		t.Fatal("id unstable")
	}
}

func TestPublishRace(t *testing.T) {
	p := &Publisher{}
	s := sampleSnapshot(t)
	p.Publish(s)
	var wg sync.WaitGroup
	for i := 0; i < 100; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			ns := *s
			ns.Revision = uint64(i + 10)
			p.Publish(&ns)
			_ = p.Load().Revision
		}(i)
	}
	wg.Wait()
	if p.Load() == nil {
		t.Fatal("nil")
	}
}
