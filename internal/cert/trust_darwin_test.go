//go:build darwin

package cert

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDarwinTrust_StatusInstallUninstallWithFakeSecurity(t *testing.T) {
	dir := t.TempDir()
	der := mustTestCADR(t)
	pemBytes := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	if err := os.WriteFile(filepath.Join(dir, "ca.crt"), pemBytes, 0o600); err != nil {
		t.Fatal(err)
	}
	fp := FingerprintSHA256(der)

	var calls []string
	trusted := false
	inKeychain := false
	d := NewDarwinTrust(dir)
	d.run = func(ctx context.Context, name string, args ...string) (string, error) {
		calls = append(calls, strings.Join(args, " "))
		joined := strings.Join(args, " ")
		switch {
		case strings.HasPrefix(joined, "find-certificate"):
			if !inKeychain {
				return "", nil
			}
			return "SHA-256 hash: " + strings.ToUpper(fp) + "\n", nil
		case strings.HasPrefix(joined, "dump-trust-settings"):
			if !trusted {
				return "SecTrustSettingsCopyCertificates: No Trust Settings were found.\n", nil
			}
			return "Number of trusted certs = 1\nCert " + strings.ToUpper(fp) + "\nFlash Proxy Local Root\n", nil
		case strings.HasPrefix(joined, "add-trusted-cert"):
			inKeychain = true
			trusted = true
			return "", nil
		case strings.HasPrefix(joined, "delete-certificate"):
			inKeychain = false
			trusted = false
			return "", nil
		default:
			return "", nil
		}
	}

	st, err := d.Status(context.Background(), der)
	if err != nil || st.State != TrustUntrusted {
		t.Fatalf("before install: %+v err=%v", st, err)
	}
	if err := d.Install(context.Background(), fp); err != nil {
		t.Fatal(err)
	}
	st, err = d.Status(context.Background(), der)
	if err != nil || st.State != TrustTrusted {
		t.Fatalf("after install: %+v err=%v", st, err)
	}
	if err := d.Uninstall(context.Background(), fp); err != nil {
		t.Fatal(err)
	}
	st, err = d.Status(context.Background(), der)
	if err != nil || st.State != TrustUntrusted {
		t.Fatalf("after uninstall: %+v err=%v", st, err)
	}
	if len(calls) < 3 {
		t.Fatalf("expected security calls, got %#v", calls)
	}
}

func mustTestCADR(t *testing.T) []byte {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "Flash Proxy Local Root test"},
		NotBefore:             time.Now().Add(-time.Minute),
		NotAfter:              time.Now().Add(24 * time.Hour),
		IsCA:                  true,
		BasicConstraintsValid: true,
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageCRLSign,
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	return der
}
