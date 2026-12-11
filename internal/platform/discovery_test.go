package platform

import (
	"os"
	"path/filepath"
	"testing"
)

func TestPublishAndLoadDiscovery(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "run", "discovery.json")
	token, err := NewSessionToken()
	if err != nil {
		t.Fatal(err)
	}
	id, err := NewInstanceID()
	if err != nil {
		t.Fatal(err)
	}
	d := Discovery{
		ProtocolVersion:  ProtocolVersion,
		InstanceID:       id,
		PID:              os.Getpid(),
		ProcessStartTime: NowUTC(),
		Port:             12345,
		Token:            token,
	}
	if err := PublishDiscovery(path, d); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm()&0o077 != 0 {
		t.Fatalf("discovery perms too open: %v", info.Mode())
	}
	got, err := LoadDiscovery(path)
	if err != nil {
		t.Fatal(err)
	}
	if got.Token != token || got.Port != 12345 || got.InstanceID != id {
		t.Fatalf("mismatch: %+v", got)
	}
	if err := RemoveDiscovery(path); err != nil {
		t.Fatal(err)
	}
}

func TestNewSessionTokenEntropy(t *testing.T) {
	a, err := NewSessionToken()
	if err != nil {
		t.Fatal(err)
	}
	b, err := NewSessionToken()
	if err != nil {
		t.Fatal(err)
	}
	if a == b {
		t.Fatal("tokens should differ")
	}
	if len(a) < 40 {
		t.Fatalf("token too short: %d", len(a))
	}
}
