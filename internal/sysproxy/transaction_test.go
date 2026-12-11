package sysproxy

import (
	"context"
	"path/filepath"
	"testing"
)

func TestApplyAndRestoreCrashWindows(t *testing.T) {
	dir := t.TempDir()
	jpath := filepath.Join(dir, "journal.json")
	initial := Snapshot{
		"ProxyEnable": {Present: true, Type: "int", Raw: "0"},
		"ProxyServer": {Present: false},
	}
	adapter := NewFakeAdapter(initial)
	journal, err := OpenJournal(jpath)
	if err != nil {
		t.Fatal(err)
	}
	tx := &Transaction{Adapter: adapter, Journal: journal}
	if err := tx.Apply(context.Background(), Endpoint{Host: "127.0.0.1", Port: 53124}, 1); err != nil {
		t.Fatal(err)
	}
	if journal.Phase != "active" {
		t.Fatalf("phase=%s", journal.Phase)
	}
	v, ok := adapter.Get("ProxyEnable")
	if !ok || v.Raw != "1" {
		t.Fatalf("%v %v", ok, v)
	}

	// Simulate crash: reload journal and restore
	journal2, err := OpenJournal(jpath)
	if err != nil {
		t.Fatal(err)
	}
	tx2 := &Transaction{Adapter: adapter, Journal: journal2}
	res, err := tx2.Restore(context.Background())
	if err != nil || res.Status != RestoreRestored {
		t.Fatalf("%v %+v", err, res)
	}
	v, _ = adapter.Get("ProxyEnable")
	if v.Raw != "0" {
		t.Fatalf("not restored: %+v", v)
	}
}

func TestApplyFailureRollsBack(t *testing.T) {
	dir := t.TempDir()
	adapter := NewFakeAdapter(Snapshot{"ProxyEnable": {Present: true, Type: "int", Raw: "0"}})
	adapter.failOn = "ProxyServer"
	journal, _ := OpenJournal(filepath.Join(dir, "j.json"))
	tx := &Transaction{Adapter: adapter, Journal: journal}
	err := tx.Apply(context.Background(), Endpoint{Host: "127.0.0.1", Port: 1}, 1)
	if err == nil {
		t.Fatal("expected fail")
	}
	v, _ := adapter.Get("ProxyEnable")
	if v.Raw != "0" {
		t.Fatalf("should rollback enable: %+v", v)
	}
}
