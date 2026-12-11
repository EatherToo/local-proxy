package config

import (
	"crypto/rand"
	"encoding/hex"
	"strings"
)

const SchemaVersion = 2

const (
	DefaultProxyPort uint16 = 10088
	DefaultLocalPort uint16 = 10087
	MaxRuleGroups           = 50
)

// Config is the persisted configuration schema v2.
type Config struct {
	Version    int            `json:"version"`
	Revision   uint64         `json:"revision"`
	RuleGroups []RuleGroup    `json:"rule_groups"`
	ModeA      ModeAConfig    `json:"mode_a"`
	ModeB      ModeBConfig    `json:"mode_b"`
	Platform   PlatformConfig `json:"platform"`
}

// RuleGroup is an ordered named ruleset; enabled is independent of mode switches.
type RuleGroup struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Enabled   bool   `json:"enabled"`
	RulesText string `json:"rules_text"`
}

type ModeAConfig struct {
	Enabled            bool   `json:"enabled"`
	InjectCORS         bool   `json:"inject_cors"`
	SystemProxyEnabled bool   `json:"system_proxy_enabled"`
	ProxyPort          uint16 `json:"proxy_port"`
	// LegacyRulesText is only used during load/migrate of pre-groups configs.
	LegacyRulesText string `json:"rules_text,omitempty"`
}

type ModeBConfig struct {
	Enabled         bool   `json:"enabled"`
	InjectCORS      bool   `json:"inject_cors"`
	LocalPort       uint16 `json:"local_port"`
	LegacyRulesText string `json:"rules_text,omitempty"`
}

type PlatformConfig struct {
	LaunchAtLogin bool `json:"launch_at_login"`
}

// Severity for diagnostics.
type Severity string

const (
	SeverityError   Severity = "error"
	SeverityWarning Severity = "warning"
	SeverityInfo    Severity = "info"
)

// Diagnostic is a line-oriented parse/validate finding.
type Diagnostic struct {
	Mode        string   `json:"mode,omitempty"`
	GroupID     string   `json:"group_id,omitempty"`
	Line        int      `json:"line"`
	ColumnStart int      `json:"column_start"`
	ColumnEnd   int      `json:"column_end"`
	Severity    Severity `json:"severity"`
	Code        string   `json:"code"`
	Message     string   `json:"message"`
	RelatedLine int      `json:"related_line,omitempty"`
}

// DefaultConfig returns first-run defaults.
func DefaultConfig() Config {
	return Config{
		Version:  SchemaVersion,
		Revision: 1,
		RuleGroups: []RuleGroup{{
			ID:      "default",
			Name:    "Default",
			Enabled: true,
			RulesText: "# 后端  HTTPS入口\n# https://openai.com  https://custom-api.example.com\n\n" +
				"# 后端  本地入口\n# https://openai.com  127.0.0.1:10087/openai\n# https://baidu.com  127.0.0.1:10087/baidu\n",
		}},
		ModeA: ModeAConfig{
			Enabled:            false,
			InjectCORS:         true,
			SystemProxyEnabled: true,
			ProxyPort:          DefaultProxyPort,
		},
		ModeB: ModeBConfig{
			Enabled:    true,
			InjectCORS: true,
			LocalPort:  DefaultLocalPort,
		},
		Platform: PlatformConfig{LaunchAtLogin: false},
	}
}

// FillDefaults patches missing/zero fields after load.
func FillDefaults(c *Config) {
	if c.ModeA.ProxyPort == 0 {
		c.ModeA.ProxyPort = DefaultProxyPort
	}
	if c.ModeB.LocalPort == 0 {
		c.ModeB.LocalPort = DefaultLocalPort
	}
	EnsureRuleGroups(c)
}

// EnsureRuleGroups migrates legacy mode_*.rules_text into rule_groups and clears legacy fields.
func EnsureRuleGroups(c *Config) {
	if len(c.RuleGroups) > 0 {
		c.ModeA.LegacyRulesText = ""
		c.ModeB.LegacyRulesText = ""
		return
	}
	var b strings.Builder
	a := strings.TrimRight(c.ModeA.LegacyRulesText, "\n")
	bb := strings.TrimRight(c.ModeB.LegacyRulesText, "\n")
	if a != "" {
		b.WriteString("# --- migrated mode A ---\n")
		b.WriteString(a)
		b.WriteByte('\n')
	}
	if bb != "" {
		if b.Len() > 0 {
			b.WriteByte('\n')
		}
		b.WriteString("# --- migrated mode B ---\n")
		b.WriteString(bb)
		b.WriteByte('\n')
	}
	if b.Len() == 0 {
		def := DefaultConfig()
		c.RuleGroups = def.RuleGroups
	} else {
		c.RuleGroups = []RuleGroup{{
			ID:        NewRuleGroupID(),
			Name:      "Default",
			Enabled:   true,
			RulesText: b.String(),
		}}
	}
	c.ModeA.LegacyRulesText = ""
	c.ModeB.LegacyRulesText = ""
}

// NewRuleGroupID returns a random 16-byte hex id.
func NewRuleGroupID() string {
	var buf [8]byte
	_, _ = rand.Read(buf[:])
	return hex.EncodeToString(buf[:])
}

// SetSingleGroupRules replaces rule_groups with one enabled group (tests/helpers).
func (c *Config) SetSingleGroupRules(text string) {
	c.RuleGroups = []RuleGroup{{
		ID: "test", Name: "Test", Enabled: true, RulesText: text,
	}}
}
