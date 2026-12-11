package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestStore_AtomicCommitAndRevision(t *testing.T) {
	dir := t.TempDir()
	s := &Store{Path: filepath.Join(dir, "config.json")}
	c, err := s.LoadOrCreate()
	if err != nil {
		t.Fatal(err)
	}
	if c.Revision != 1 || !c.ModeB.Enabled || c.ModeA.Enabled {
		t.Fatalf("%+v", c)
	}
	info, _ := os.Stat(s.Path)
	if info.Mode().Perm()&0o077 != 0 {
		t.Fatalf("perms %v", info.Mode())
	}
	c.Revision = 2
	c.ModeB.LocalPort = 7891
	if err := s.ConditionalCommit(1, c); err != nil {
		t.Fatal(err)
	}
	if err := s.ConditionalCommit(1, c); err != ErrRevisionConflict {
		t.Fatalf("want conflict got %v", err)
	}
}

func TestStore_CorruptNotOverwritten(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.json")
	if err := os.WriteFile(path, []byte("{bad"), 0o600); err != nil {
		t.Fatal(err)
	}
	s := &Store{Path: path}
	_, err := s.LoadOrCreate()
	if err == nil {
		t.Fatal("expected corrupt error")
	}
	data, _ := os.ReadFile(path)
	if string(data) != "{bad" {
		t.Fatal("corrupt file was overwritten")
	}
}
