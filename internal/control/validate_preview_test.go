package control

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"testing"
)

func TestValidate_ReturnsPreviewAndOverriddenShape(t *testing.T) {
	s, c := startTestServer(t)
	cand := c.Config
	cand.ModeA.Enabled = true
	cand.ModeB.Enabled = true
	cand.SetSingleGroupRules(
		"https://openai.com  https://api.openai.com\n" +
			"https://a.example  127.0.0.1:10087/x\n" +
			"https://b.example  127.0.0.1:10087/x\n",
	)
	body, _ := json.Marshal(ValidateRequest{
		BaseRevision: c.Config.Revision,
		DraftID:      "ui:preview",
		Candidate:    cand,
	})
	req, _ := http.NewRequest(http.MethodPost, fmt.Sprintf("http://127.0.0.1:%d/v1/config/validate", s.Port), bytes.NewReader(body))
	req.Host = fmt.Sprintf("127.0.0.1:%d", s.Port)
	req.Header.Set("Authorization", "Bearer "+c.Token())
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		t.Fatalf("status %d", resp.StatusCode)
	}
	var env Envelope
	if err := json.NewDecoder(resp.Body).Decode(&env); err != nil {
		t.Fatal(err)
	}
	data, ok := env.Data.(map[string]any)
	if !ok {
		// encoding/json may leave Data as map via useNumber; re-marshal
		raw, _ := json.Marshal(env.Data)
		if err := json.Unmarshal(raw, &data); err != nil {
			t.Fatalf("data type %T", env.Data)
		}
	}
	if data["valid"] != true {
		t.Fatalf("valid=%v", data["valid"])
	}
	preview, _ := data["preview"].([]any)
	if len(preview) != 2 { // one A + winning B
		t.Fatalf("preview len=%d want 2: %#v", len(preview), preview)
	}
	var sawA, sawB bool
	for _, item := range preview {
		row, _ := item.(map[string]any)
		if row["mode"] == "a" {
			sawA = true
			if row["source_line"] != float64(1) {
				t.Fatalf("a source_line=%v", row["source_line"])
			}
			if row["effective"] != true {
				t.Fatal("a should be effective")
			}
			id, _ := row["rule_id"].(string)
			if len(id) != 64 {
				t.Fatalf("rule_id=%q", id)
			}
		}
		if row["mode"] == "b" {
			sawB = true
			if row["source_line"] != float64(3) {
				t.Fatalf("b winner source_line=%v", row["source_line"])
			}
			prefix, _ := row["prefix"].(string)
			if prefix != "/x" {
				t.Fatalf("prefix=%q", prefix)
			}
			entry, _ := row["entry_url"].(string)
			if entry != "http://127.0.0.1:10087/x" {
				t.Fatalf("entry_url=%q", entry)
			}
		}
		for _, key := range []string{"rule_id", "mode", "source_line", "entry_url", "backend_url", "prefix", "effective"} {
			if _, ok := row[key]; !ok {
				t.Fatalf("preview missing %s in %#v", key, row)
			}
		}
	}
	if !sawA || !sawB {
		t.Fatalf("sawA=%v sawB=%v", sawA, sawB)
	}
	overridden, _ := data["overridden"].([]any)
	if len(overridden) != 1 {
		t.Fatalf("overridden=%#v", overridden)
	}
	ov, _ := overridden[0].(map[string]any)
	if ov["mode"] != "b" || ov["source_line"] != float64(2) || ov["winner_line"] != float64(3) {
		t.Fatalf("overridden shape %#v", ov)
	}
}
