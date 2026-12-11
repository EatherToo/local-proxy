//go:build darwin

package cert

import (
	"bytes"
	"context"
	"crypto/sha1"
	"crypto/x509"
	"encoding/hex"
	"encoding/pem"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// DarwinTrust installs the product CA into the login keychain with trustRoot.
// Interim path until the authorized helper / Security.framework wiring lands.
type DarwinTrust struct {
	CADir string
	run   func(ctx context.Context, name string, args ...string) (string, error)
}

func NewDarwinTrust(caDir string) *DarwinTrust {
	return &DarwinTrust{CADir: caDir, run: runSecurity}
}

func DefaultTrust(caDir string) TrustManager {
	return NewDarwinTrust(caDir)
}

func runSecurity(ctx context.Context, name string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = err.Error()
		}
		return stdout.String(), fmt.Errorf("%s: %s", name, msg)
	}
	return stdout.String(), nil
}

func (d *DarwinTrust) loginKeychain() string {
	home, _ := os.UserHomeDir()
	return filepath.Join(home, "Library", "Keychains", "login.keychain-db")
}

func (d *DarwinTrust) Status(ctx context.Context, caDER []byte) (TrustStatus, error) {
	if len(caDER) == 0 {
		return TrustStatus{State: TrustNotCreated, StoreScope: "login"}, nil
	}
	fp := FingerprintSHA256(caDER)
	base := TrustStatus{FingerprintSHA256: fp, StoreScope: "login"}
	if cert, err := x509.ParseCertificate(caDER); err == nil {
		base.Subject = cert.Subject.CommonName
		base.NotAfter = cert.NotAfter
	}
	out, err := d.run(ctx, "security", "find-certificate", "-a", "-Z", d.loginKeychain())
	if err != nil {
		// Empty keychain / no matches often still exit 0; treat hard failures as unknown.
		base.State = TrustUnknown
		base.ReasonCode = "keychain_query_failed"
		return base, nil
	}
	if !fingerprintInFindOutput(out, fp) {
		base.State = TrustUntrusted
		return base, nil
	}
	trustOut, _ := d.run(ctx, "security", "dump-trust-settings")
	if trustSettingsCover(trustOut, fp) || trustSettingsCover(trustOut, strings.ToUpper(fp)) {
		base.State = TrustTrusted
		return base, nil
	}
	// Present in keychain but no trust settings → not trusted for TLS MITM.
	base.State = TrustUntrusted
	base.ReasonCode = "present_untrusted"
	return base, nil
}

func (d *DarwinTrust) Install(ctx context.Context, expectedFingerprint string) error {
	der, err := d.loadCADER()
	if err != nil {
		return err
	}
	fp := FingerprintSHA256(der)
	if expectedFingerprint != "" && !strings.EqualFold(expectedFingerprint, fp) {
		return fmt.Errorf("certificate_changed")
	}
	tmp, err := os.CreateTemp("", "flashproxy-ca-*.crt")
	if err != nil {
		return err
	}
	path := tmp.Name()
	defer os.Remove(path)
	if err := pem.Encode(tmp, &pem.Block{Type: "CERTIFICATE", Bytes: der}); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	// May show an authorization dialog; caller should use a generous timeout.
	if _, err := d.run(ctx, "security", "add-trusted-cert", "-r", "trustRoot", "-k", d.loginKeychain(), path); err != nil {
		return fmt.Errorf("install_failed: %w", err)
	}
	return nil
}

func (d *DarwinTrust) Uninstall(ctx context.Context, expectedFingerprint string) error {
	der, err := d.loadCADER()
	if err != nil {
		return nil
	}
	fp256 := FingerprintSHA256(der)
	if expectedFingerprint != "" && !strings.EqualFold(expectedFingerprint, fp256) {
		return fmt.Errorf("certificate_changed")
	}
	// security delete-certificate -Z expects SHA-1.
	sum := sha1.Sum(der)
	fp1 := strings.ToUpper(hex.EncodeToString(sum[:]))
	if _, err := d.run(ctx, "security", "delete-certificate", "-Z", fp1, d.loginKeychain()); err != nil {
		if !strings.Contains(strings.ToLower(err.Error()), "not found") &&
			!strings.Contains(err.Error(), "could not be found") {
			return err
		}
	}
	return nil
}

func (d *DarwinTrust) loadCADER() ([]byte, error) {
	pemBytes, err := os.ReadFile(filepath.Join(d.CADir, "ca.crt"))
	if err != nil {
		return nil, err
	}
	block, _ := pem.Decode(pemBytes)
	if block == nil || block.Type != "CERTIFICATE" {
		return nil, fmt.Errorf("ca.crt invalid")
	}
	return block.Bytes, nil
}

func fingerprintInFindOutput(out, fp string) bool {
	want := strings.ToUpper(fp)
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "SHA-256 hash:") {
			got := strings.ToUpper(strings.TrimSpace(strings.TrimPrefix(line, "SHA-256 hash:")))
			if got == want {
				return true
			}
		}
	}
	return false
}

func trustSettingsCover(out, fp string) bool {
	if strings.TrimSpace(out) == "" || strings.Contains(out, "No Trust Settings") {
		return false
	}
	return strings.Contains(strings.ToUpper(out), strings.ToUpper(fp)) ||
		strings.Contains(out, "Flash Proxy Local Root") ||
		strings.Contains(out, "LocalProxy Local Root") // pre-rename installs
}
