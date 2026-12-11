package config

import "testing"

func setGroup(c *Config, text string) {
	c.RuleGroups = []RuleGroup{{ID: "t", Name: "T", Enabled: true, RulesText: text}}
	c.ModeA.Enabled = true
	c.ModeB.Enabled = true
}

func TestValidate_DuplicateBRootLastWins(t *testing.T) {
	c := DefaultConfig()
	setGroup(&c, ""+
		"https://openai.com  127.0.0.1:10087\n"+
		"https://baidu.com  127.0.0.1:10087\n"+
		"https://third.com  127.0.0.1:10087\n")
	vr := Validate(c)
	if !vr.OK {
		t.Fatalf("diags=%v", vr.Diagnostics)
	}
	if len(vr.RulesB) != 1 {
		t.Fatalf("want 1 rule got %d", len(vr.RulesB))
	}
	if vr.RulesB[0].Backend.URL.Hostname() != "third.com" {
		t.Fatalf("backend=%s", vr.RulesB[0].Backend.URL.String())
	}
	if len(vr.Overridden) < 2 {
		t.Fatalf("overridden=%d", len(vr.Overridden))
	}
}

func TestValidate_NestedPrefixesOK(t *testing.T) {
	c := DefaultConfig()
	setGroup(&c, ""+
		"https://a.com  127.0.0.1:10087/openai\n"+
		"https://b.com  127.0.0.1:10087/openai/v1\n")
	vr := Validate(c)
	if !vr.OK || len(vr.RulesB) != 2 {
		t.Fatalf("ok=%v rules=%d diags=%v", vr.OK, len(vr.RulesB), vr.Diagnostics)
	}
}

func TestValidate_ErrorKeepsOKFalse(t *testing.T) {
	c := DefaultConfig()
	setGroup(&c, "https://a.com?x=1  https://e.com\n")
	vr := Validate(c)
	if vr.OK {
		t.Fatal("expected failure")
	}
}

func TestValidate_RouteLoop(t *testing.T) {
	c := DefaultConfig()
	setGroup(&c, "http://127.0.0.1:10087  127.0.0.1:10087/x\n")
	vr := Validate(c)
	found := false
	for _, d := range vr.Diagnostics {
		if d.Code == "route_loop" {
			found = true
		}
	}
	if vr.OK || !found {
		t.Fatalf("want route_loop: %+v", vr.Diagnostics)
	}
}
