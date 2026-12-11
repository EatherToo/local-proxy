package cert

import (
	"context"
	"crypto/x509"
	"os"
	"path/filepath"
	"sync"
	"testing"
)

func TestEnsureCA_OnlyWhenRequested(t *testing.T) {
	dir := t.TempDir()
	a, err := EnsureCA(filepath.Join(dir, "ca"), "abcd")
	if err != nil {
		t.Fatal(err)
	}
	if a.Fingerprint() == "" {
		t.Fatal("empty fp")
	}
	if a.Cert.IsCA != true || a.Cert.MaxPathLen != 0 {
		t.Fatalf("%+v", a.Cert)
	}
	info, _ := os.Stat(filepath.Join(dir, "ca", "ca.key"))
	if info.Mode().Perm()&0o077 != 0 {
		t.Fatalf("key perms %v", info.Mode())
	}
	pub := ExportPublicPEM(a)
	if len(pub) == 0 || contains(string(pub), "PRIVATE") {
		t.Fatal("export must be public only")
	}
}

func TestLeafSANAndSingleflight(t *testing.T) {
	dir := t.TempDir()
	a, err := EnsureCA(dir, "x")
	if err != nil {
		t.Fatal(err)
	}
	cache := NewCache(a, 1024)
	var wg sync.WaitGroup
	for i := 0; i < 50; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, err := cache.GetOrIssue("api.example.com")
			if err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if cache.Len() != 1 {
		t.Fatalf("len=%d", cache.Len())
	}
	cert, _ := cache.GetOrIssue("api.example.com")
	leaf, err := x509.ParseCertificate(cert.Certificate[0])
	if err != nil {
		t.Fatal(err)
	}
	if len(leaf.DNSNames) != 1 || leaf.DNSNames[0] != "api.example.com" {
		t.Fatalf("%v", leaf.DNSNames)
	}
}

func TestMemoryTrust(t *testing.T) {
	dir := t.TempDir()
	a, _ := EnsureCA(dir, "t")
	tm := NewMemoryTrust()
	st, _ := tm.Status(context.Background(), a.Cert.Raw)
	if st.State != TrustUntrusted {
		t.Fatal(st)
	}
	_ = tm.Install(context.Background(), a.Fingerprint())
	st, _ = tm.Status(context.Background(), a.Cert.Raw)
	if st.State != TrustTrusted {
		t.Fatal(st)
	}
}

func contains(s, sub string) bool {
	return len(s) >= len(sub) && (s == sub || len(sub) == 0 ||
		func() bool {
			for i := 0; i+len(sub) <= len(s); i++ {
				if s[i:i+len(sub)] == sub {
					return true
				}
			}
			return false
		}())
}
