//go:build darwin

package sysproxy

import (
	"context"
	"path/filepath"
	"strings"
	"testing"
)

func TestDarwinAdapter_BuildPlanAndApplyUsesNetworksetup(t *testing.T) {
	var calls [][]string
	d := NewDarwinAdapter()
	d.run = func(ctx context.Context, name string, args ...string) (string, error) {
		calls = append(calls, append([]string{name}, args...))
		joined := strings.Join(args, " ")
		switch {
		case joined == "-listallnetworkservices":
			return "An asterisk (*) denotes that a network service is disabled.\n*USB Off\nWi-Fi\n", nil
		case strings.HasPrefix(joined, "-getwebproxy Wi-Fi"):
			return "Enabled: No\nServer: \nPort: 0\nAuthenticated Proxy Enabled: 0\n", nil
		case strings.HasPrefix(joined, "-getsecurewebproxy Wi-Fi"):
			return "Enabled: No\nServer: \nPort: 0\nAuthenticated Proxy Enabled: 0\n", nil
		case strings.HasPrefix(joined, "-getautoproxyurl Wi-Fi"):
			return "URL: \nEnabled: No\n", nil
		case strings.HasPrefix(joined, "-getproxyautodiscovery Wi-Fi"):
			return "Auto Proxy Discovery: Off\n", nil
		default:
			return "", nil
		}
	}

	ctx := context.Background()
	before, err := d.Snapshot(ctx, "user")
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := before[svcKey("Wi-Fi", "http.enabled")]; !ok {
		t.Fatalf("missing wifi keys: %#v", before)
	}
	if _, ok := before[svcKey("USB Off", "http.enabled")]; ok {
		t.Fatal("disabled service should be skipped")
	}

	plan, err := d.BuildPlan(before, Endpoint{Host: "127.0.0.1", Port: 10088})
	if err != nil {
		t.Fatal(err)
	}
	if len(plan.Steps) == 0 {
		t.Fatal("empty plan")
	}

	dir := t.TempDir()
	j, err := OpenJournal(filepath.Join(dir, "proxy.journal"))
	if err != nil {
		t.Fatal(err)
	}
	tx := &Transaction{Adapter: d, Journal: j}
	if err := tx.Apply(ctx, Endpoint{Host: "127.0.0.1", Port: 10088}, 1); err != nil {
		t.Fatal(err)
	}

	want := []string{
		"-setwebproxy Wi-Fi 127.0.0.1 10088",
		"-setsecurewebproxy Wi-Fi 127.0.0.1 10088",
		"-setautoproxystate Wi-Fi off",
		"-setproxyautodiscovery Wi-Fi Off",
		"-setwebproxystate Wi-Fi on",
		"-setsecurewebproxystate Wi-Fi on",
	}
	got := flatArgs(calls)
	for _, w := range want {
		if !containsArgLine(got, w) {
			t.Fatalf("missing call %q in %#v", w, got)
		}
	}

	res, err := tx.Restore(ctx)
	if err != nil {
		t.Fatal(err)
	}
	if res.Status != RestoreRestored {
		t.Fatalf("restore=%s", res.Status)
	}
	if !containsArgLine(flatArgs(calls), "-setwebproxystate Wi-Fi off") {
		t.Fatalf("restore should disable web proxy: %#v", flatArgs(calls))
	}
}

func flatArgs(calls [][]string) []string {
	var out []string
	for _, c := range calls {
		if len(c) == 0 {
			continue
		}
		out = append(out, strings.Join(c[1:], " "))
	}
	return out
}

func containsArgLine(lines []string, want string) bool {
	for _, line := range lines {
		if line == want {
			return true
		}
	}
	return false
}
