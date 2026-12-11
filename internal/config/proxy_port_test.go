package config

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestDefaultConfig_ProxyPort10088(t *testing.T) {
	c := DefaultConfig()
	if c.ModeA.ProxyPort != 10088 {
		t.Fatalf("default proxy_port=%d want 10088", c.ModeA.ProxyPort)
	}
	if c.ModeB.LocalPort != 10087 {
		t.Fatalf("default local_port=%d want 10087", c.ModeB.LocalPort)
	}
}

func TestStore_LoadMissingProxyPortFills10088(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	// legacy v2 without proxy_port
	raw := `{
  "version": 2,
  "revision": 3,
  "mode_a": {
    "enabled": false,
    "rules_text": "",
    "inject_cors": true,
    "system_proxy_enabled": true
  },
  "mode_b": {
    "enabled": true,
    "rules_text": "",
    "inject_cors": true,
    "local_port": 10087
  },
  "platform": {"launch_at_login": false}
}`
	if err := os.WriteFile(path, []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
	s := &Store{Path: path}
	c, err := s.Load()
	if err != nil {
		t.Fatal(err)
	}
	if c.ModeA.ProxyPort != 10088 {
		t.Fatalf("loaded proxy_port=%d want 10088", c.ModeA.ProxyPort)
	}
	if c.Revision != 3 {
		t.Fatalf("revision=%d", c.Revision)
	}
}

func TestValidate_ProxyPortRange(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.ProxyPort = 80
	vr := Validate(c)
	if vr.OK {
		t.Fatal("expected proxy_port_range failure")
	}
	found := false
	for _, d := range vr.Diagnostics {
		if d.Code == "proxy_port_range" {
			found = true
		}
	}
	if !found {
		t.Fatalf("want proxy_port_range: %+v", vr.Diagnostics)
	}
}

func TestValidate_PortsConflict(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.ProxyPort = 10087
	c.ModeB.LocalPort = 10087
	vr := Validate(c)
	if vr.OK {
		t.Fatal("expected ports_conflict")
	}
	found := false
	for _, d := range vr.Diagnostics {
		if d.Code == "ports_conflict" {
			found = true
		}
	}
	if !found {
		t.Fatalf("want ports_conflict: %+v", vr.Diagnostics)
	}
}

func TestValidate_ProxyPortInRouteLoop(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.ProxyPort = 18080
	c.ModeB.LocalPort = 10087
	c.ModeA.Enabled = true
	c.RuleGroups = []RuleGroup{{
		ID: "t", Name: "T", Enabled: true,
		RulesText: "http://127.0.0.1:18080  https://loop.example.com\n",
	}}
	vr := Validate(c)
	found := false
	for _, d := range vr.Diagnostics {
		if d.Code == "route_loop" {
			found = true
		}
	}
	if vr.OK || !found {
		t.Fatalf("want route_loop via proxy_port: %+v", vr.Diagnostics)
	}
}

func TestDefaultConfig_JSONIncludesProxyPort(t *testing.T) {
	data, err := json.Marshal(DefaultConfig())
	if err != nil {
		t.Fatal(err)
	}
	var raw map[string]any
	if err := json.Unmarshal(data, &raw); err != nil {
		t.Fatal(err)
	}
	modeA, _ := raw["mode_a"].(map[string]any)
	if modeA["proxy_port"].(float64) != 10088 {
		t.Fatalf("json proxy_port=%v", modeA["proxy_port"])
	}
}
