//go:build darwin

package sysproxy

import (
	"bytes"
	"context"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"sync"
)

// DarwinAdapter applies HTTP/HTTPS system proxy via networksetup for enabled
// network services. Replaced by SCPreferences + helper when packaging lands.
type DarwinAdapter struct {
	run func(ctx context.Context, name string, args ...string) (string, error)

	mu       sync.Mutex
	httpHost map[string]string
	httpsHost map[string]string
}

func NewDarwinAdapter() *DarwinAdapter {
	return &DarwinAdapter{
		run:       runCommand,
		httpHost:  map[string]string{},
		httpsHost: map[string]string{},
	}
}

func runCommand(ctx context.Context, name string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, name, args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			msg = err.Error()
		}
		return "", fmt.Errorf("%s %v: %s", name, args, msg)
	}
	return stdout.String(), nil
}

func (d *DarwinAdapter) ProbeRecovery(ctx context.Context) (Capability, error) {
	if _, err := d.run(ctx, "networksetup", "-listallnetworkservices"); err != nil {
		return Capability{Reason: err.Error()}, err
	}
	return Capability{CanSnapshot: true, CanApply: true, CanRestore: true}, nil
}

func (d *DarwinAdapter) Snapshot(ctx context.Context, scope string) (Snapshot, error) {
	services, err := d.listEnabledServices(ctx)
	if err != nil {
		return nil, err
	}
	out := Snapshot{}
	for _, svc := range services {
		if err := d.captureService(ctx, out, svc); err != nil {
			return nil, err
		}
	}
	return out, nil
}

func (d *DarwinAdapter) BuildPlan(before Snapshot, ep Endpoint) (Plan, error) {
	if ep.Host == "" || ep.Port < 1 || ep.Port > 65535 {
		return Plan{}, fmt.Errorf("invalid proxy endpoint")
	}
	services := servicesFromSnapshot(before)
	if len(services) == 0 {
		return Plan{}, fmt.Errorf("no enabled network services to take over")
	}
	port := strconv.Itoa(ep.Port)
	var steps []Step
	for _, svc := range services {
		steps = append(steps,
			Step{Key: svcKey(svc, "http.host"), Value: TypedValue{Present: true, Type: "string", Raw: ep.Host}},
			Step{Key: svcKey(svc, "http.port"), Value: TypedValue{Present: true, Type: "int", Raw: port}},
			Step{Key: svcKey(svc, "https.host"), Value: TypedValue{Present: true, Type: "string", Raw: ep.Host}},
			Step{Key: svcKey(svc, "https.port"), Value: TypedValue{Present: true, Type: "int", Raw: port}},
			Step{Key: svcKey(svc, "pac.enabled"), Value: TypedValue{Present: true, Type: "bool", Raw: "0"}},
			Step{Key: svcKey(svc, "autodiscovery"), Value: TypedValue{Present: true, Type: "bool", Raw: "0"}},
			Step{Key: svcKey(svc, "http.enabled"), Value: TypedValue{Present: true, Type: "bool", Raw: "1"}},
			Step{Key: svcKey(svc, "https.enabled"), Value: TypedValue{Present: true, Type: "bool", Raw: "1"}},
		)
	}
	return Plan{Scope: "user", Steps: steps}, nil
}

func (d *DarwinAdapter) ReadOwned(ctx context.Context, plan Plan) (Observed, error) {
	snap, err := d.Snapshot(ctx, plan.Scope)
	return Observed{Values: snap}, err
}

func (d *DarwinAdapter) ApplyStep(ctx context.Context, step Step) error {
	svc, field, ok := parseSvcKey(step.Key)
	if !ok {
		return fmt.Errorf("unsupported step key %q", step.Key)
	}
	raw := strings.TrimSpace(step.Value.Raw)
	switch field {
	case "http.host":
		d.mu.Lock()
		d.httpHost[svc] = raw
		d.mu.Unlock()
		return nil
	case "https.host":
		d.mu.Lock()
		d.httpsHost[svc] = raw
		d.mu.Unlock()
		return nil
	case "http.port":
		d.mu.Lock()
		host := d.httpHost[svc]
		delete(d.httpHost, svc)
		d.mu.Unlock()
		if strings.TrimSpace(host) == "" {
			// Restoring a previously-disabled proxy: skip host write; enabled=off follows.
			return nil
		}
		_, err := d.run(ctx, "networksetup", "-setwebproxy", svc, host, raw)
		return err
	case "https.port":
		d.mu.Lock()
		host := d.httpsHost[svc]
		delete(d.httpsHost, svc)
		d.mu.Unlock()
		if strings.TrimSpace(host) == "" {
			return nil
		}
		_, err := d.run(ctx, "networksetup", "-setsecurewebproxy", svc, host, raw)
		return err
	case "http.enabled":
		_, err := d.run(ctx, "networksetup", "-setwebproxystate", svc, onOff(raw))
		return err
	case "https.enabled":
		_, err := d.run(ctx, "networksetup", "-setsecurewebproxystate", svc, onOff(raw))
		return err
	case "pac.enabled":
		_, err := d.run(ctx, "networksetup", "-setautoproxystate", svc, onOff(raw))
		return err
	case "autodiscovery":
		state := "Off"
		if isOn(raw) {
			state = "On"
		}
		_, err := d.run(ctx, "networksetup", "-setproxyautodiscovery", svc, state)
		return err
	default:
		return fmt.Errorf("unknown field %s", field)
	}
}

func (d *DarwinAdapter) RestoreOwned(ctx context.Context, journal *Journal) (RestoreResult, error) {
	if journal == nil {
		return RestoreResult{Status: RestoreUnsupported}, fmt.Errorf("nil journal")
	}
	seen := map[string]struct{}{}
	var services []string
	for _, step := range journal.Plan.Steps {
		svc, _, ok := parseSvcKey(step.Key)
		if !ok {
			continue
		}
		if _, ok := seen[svc]; ok {
			continue
		}
		seen[svc] = struct{}{}
		services = append(services, svc)
	}
	fields := []string{"http.host", "http.port", "https.host", "https.port", "pac.enabled", "autodiscovery", "http.enabled", "https.enabled"}
	for _, svc := range services {
		for _, field := range fields {
			key := svcKey(svc, field)
			val, ok := journal.Before[key]
			if !ok {
				val = defaultRestoreValue(field)
			}
			if err := d.ApplyStep(ctx, Step{Key: key, Value: val}); err != nil {
				return RestoreResult{Status: RestoreRetryable, IncompleteScopes: []string{svc}}, err
			}
		}
	}
	return RestoreResult{Status: RestoreRestored}, nil
}

func (d *DarwinAdapter) Watch(ctx context.Context) (<-chan Change, error) {
	ch := make(chan Change)
	go func() {
		<-ctx.Done()
		close(ch)
	}()
	return ch, nil
}

func DefaultAdapter() Adapter {
	return NewDarwinAdapter()
}

func (d *DarwinAdapter) listEnabledServices(ctx context.Context) ([]string, error) {
	out, err := d.run(ctx, "networksetup", "-listallnetworkservices")
	if err != nil {
		return nil, err
	}
	var services []string
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "An asterisk") {
			continue
		}
		if strings.HasPrefix(line, "*") {
			continue
		}
		services = append(services, line)
	}
	return services, nil
}

func (d *DarwinAdapter) captureService(ctx context.Context, out Snapshot, svc string) error {
	httpOut, err := d.run(ctx, "networksetup", "-getwebproxy", svc)
	if err != nil {
		return err
	}
	httpsOut, err := d.run(ctx, "networksetup", "-getsecurewebproxy", svc)
	if err != nil {
		return err
	}
	http := parseProxyBlock(httpOut)
	https := parseProxyBlock(httpsOut)
	out[svcKey(svc, "http.enabled")] = boolTV(http.Enabled)
	out[svcKey(svc, "http.host")] = stringTV(http.Server)
	out[svcKey(svc, "http.port")] = intTV(http.Port)
	out[svcKey(svc, "https.enabled")] = boolTV(https.Enabled)
	out[svcKey(svc, "https.host")] = stringTV(https.Server)
	out[svcKey(svc, "https.port")] = intTV(https.Port)

	pac := "0"
	if pacOut, err := d.run(ctx, "networksetup", "-getautoproxyurl", svc); err == nil && enabledYes(pacOut) {
		pac = "1"
	}
	out[svcKey(svc, "pac.enabled")] = boolTV(pac == "1")

	auto := "0"
	if autoOut, err := d.run(ctx, "networksetup", "-getproxyautodiscovery", svc); err == nil && enabledYes(autoOut) {
		auto = "1"
	}
	out[svcKey(svc, "autodiscovery")] = boolTV(auto == "1")
	return nil
}

type proxyBlock struct {
	Enabled bool
	Server  string
	Port    int
}

func parseProxyBlock(text string) proxyBlock {
	var b proxyBlock
	for _, line := range strings.Split(text, "\n") {
		line = strings.TrimSpace(line)
		lower := strings.ToLower(line)
		switch {
		case strings.HasPrefix(lower, "enabled:"):
			b.Enabled = strings.Contains(lower, "yes")
		case strings.HasPrefix(lower, "server:"):
			b.Server = strings.TrimSpace(line[len("Server:"):])
		case strings.HasPrefix(lower, "port:"):
			fmt.Sscanf(strings.TrimSpace(line[len("Port:"):]), "%d", &b.Port)
		}
	}
	return b
}

func enabledYes(text string) bool {
	lower := strings.ToLower(text)
	return strings.Contains(lower, "enabled") && strings.Contains(lower, "yes")
}

func svcKey(service, field string) string {
	return "svc|" + service + "|" + field
}

func parseSvcKey(key string) (service, field string, ok bool) {
	parts := strings.Split(key, "|")
	if len(parts) != 3 || parts[0] != "svc" || parts[1] == "" || parts[2] == "" {
		return "", "", false
	}
	return parts[1], parts[2], true
}

func servicesFromSnapshot(snap Snapshot) []string {
	seen := map[string]struct{}{}
	var out []string
	for k := range snap {
		svc, _, ok := parseSvcKey(k)
		if !ok {
			continue
		}
		if _, ok := seen[svc]; ok {
			continue
		}
		seen[svc] = struct{}{}
		out = append(out, svc)
	}
	return out
}

func boolTV(on bool) TypedValue {
	raw := "0"
	if on {
		raw = "1"
	}
	return TypedValue{Present: true, Type: "bool", Raw: raw}
}

func stringTV(s string) TypedValue {
	return TypedValue{Present: true, Type: "string", Raw: s}
}

func intTV(n int) TypedValue {
	return TypedValue{Present: true, Type: "int", Raw: strconv.Itoa(n)}
}

func isOn(raw string) bool {
	return raw == "1" || strings.EqualFold(raw, "true") || strings.EqualFold(raw, "yes") || strings.EqualFold(raw, "on")
}

func onOff(raw string) string {
	if isOn(raw) {
		return "on"
	}
	return "off"
}

func defaultRestoreValue(field string) TypedValue {
	switch field {
	case "http.host", "https.host":
		return stringTV("")
	case "http.port", "https.port":
		return intTV(0)
	default:
		return boolTV(false)
	}
}
