package platform

import (
	"os"
	"path/filepath"
	"testing"
)

func TestMergeLegacyInto_PrefersLargerConfigAndCopiesCA(t *testing.T) {
	root := t.TempDir()
	legacy := filepath.Join(root, "LocalProxy")
	neu := filepath.Join(root, "FlashProxy")
	if err := os.MkdirAll(filepath.Join(legacy, "ca"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(legacy, "ca", "ca.crt"), []byte("LEGACY-CA"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(legacy, "config.json"), []byte(`{"revision":26,"rules":"long"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(neu, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(neu, "config.json"), []byte(`{"revision":1}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(neu, "prefs.json"), []byte(`{}`), 0o644); err != nil {
		t.Fatal(err)
	}

	if err := mergeLegacyInto(legacy, neu); err != nil {
		t.Fatal(err)
	}
	got, err := os.ReadFile(filepath.Join(neu, "config.json"))
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != `{"revision":26,"rules":"long"}` {
		t.Fatalf("config not replaced: %s", got)
	}
	ca, err := os.ReadFile(filepath.Join(neu, "ca", "ca.crt"))
	if err != nil {
		t.Fatal(err)
	}
	if string(ca) != "LEGACY-CA" {
		t.Fatalf("ca not copied: %s", ca)
	}
	if _, err := os.Stat(filepath.Join(neu, "prefs.json")); err != nil {
		t.Fatal("prefs should remain")
	}
}
