package config

import (
	"encoding/json"
	"testing"
)

func TestEnsureRuleGroups_MigratesLegacyRulesText(t *testing.T) {
	raw := []byte(`{
		"version":2,"revision":3,
		"mode_a":{"enabled":false,"rules_text":"https://api.test  https://entry.test\n","inject_cors":true,"system_proxy_enabled":false,"proxy_port":10088},
		"mode_b":{"enabled":true,"rules_text":"https://b.test  127.0.0.1:10087/x\n","inject_cors":true,"local_port":10087},
		"platform":{"launch_at_login":false}
	}`)
	c, err := MigrateV1(raw)
	if err != nil {
		t.Fatal(err)
	}
	if len(c.RuleGroups) != 1 || c.RuleGroups[0].Name != "Default" {
		t.Fatalf("groups=%+v", c.RuleGroups)
	}
	if c.ModeA.LegacyRulesText != "" || c.ModeB.LegacyRulesText != "" {
		t.Fatalf("legacy not cleared: a=%q b=%q", c.ModeA.LegacyRulesText, c.ModeB.LegacyRulesText)
	}
	if c.RuleGroups[0].RulesText == "" {
		t.Fatal("empty migrated text")
	}
}

func TestValidate_ClassifyAndDualSwitch(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.Enabled = false
	c.ModeB.Enabled = true
	c.RuleGroups = []RuleGroup{{
		ID: "g1", Name: "G1", Enabled: true,
		RulesText: "https://openai.com  https://a.example\nhttps://b.com  127.0.0.1:10087/\n",
	}}
	vr := Validate(c)
	if !vr.OK {
		t.Fatalf("diags=%+v", vr.Diagnostics)
	}
	if len(vr.RulesA) != 0 {
		t.Fatalf("mode A off → no RulesA, got %d", len(vr.RulesA))
	}
	if len(vr.RulesB) != 1 {
		t.Fatalf("want 1 RulesB got %d", len(vr.RulesB))
	}

	c.RuleGroups[0].Enabled = false
	c.ModeB.Enabled = true
	vr = Validate(c)
	if len(vr.RulesB) != 0 {
		t.Fatalf("group off → no RulesB, got %d", len(vr.RulesB))
	}

	c.ModeA.Enabled = true
	c.RuleGroups[0].Enabled = true
	vr = Validate(c)
	if len(vr.RulesA) != 1 || len(vr.RulesB) != 1 {
		t.Fatalf("both on: A=%d B=%d diags=%+v", len(vr.RulesA), len(vr.RulesB), vr.Diagnostics)
	}
}

func TestValidate_UnknownEntry(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.Enabled = true
	c.RuleGroups = []RuleGroup{{
		ID: "g1", Name: "G1", Enabled: true,
		RulesText: "https://openai.com  not-a-valid-entry\n",
	}}
	vr := Validate(c)
	if vr.OK {
		t.Fatal("expected invalid")
	}
	found := false
	for _, d := range vr.Diagnostics {
		if d.Code == "entry_mode_unknown" || d.Code == "entry_b_hostport" || d.Code == "entry_a_scheme" {
			found = true
		}
	}
	if !found {
		t.Fatalf("diags=%+v", vr.Diagnostics)
	}
}

func TestValidate_MultiGroupBothEnabled(t *testing.T) {
	c := DefaultConfig()
	c.ModeA.Enabled = true
	c.ModeB.Enabled = true
	c.RuleGroups = []RuleGroup{
		{ID: "a", Name: "A", Enabled: true, RulesText: "https://x.com  https://a1.example\n"},
		{ID: "b", Name: "B", Enabled: true, RulesText: "https://y.com  https://a2.example\nhttps://z.com  127.0.0.1:10087/z\n"},
	}
	vr := Validate(c)
	if !vr.OK {
		t.Fatalf("%+v", vr.Diagnostics)
	}
	if len(vr.RulesA) != 2 || len(vr.RulesB) != 1 {
		t.Fatalf("A=%d B=%d", len(vr.RulesA), len(vr.RulesB))
	}
}

func TestConfigJSON_OmitsLegacyRulesText(t *testing.T) {
	c := DefaultConfig()
	b, err := json.Marshal(c)
	if err != nil {
		t.Fatal(err)
	}
	var m map[string]any
	_ = json.Unmarshal(b, &m)
	ma := m["mode_a"].(map[string]any)
	if _, ok := ma["rules_text"]; ok {
		t.Fatalf("rules_text should be omitted: %v", ma)
	}
}
