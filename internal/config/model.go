package config

const SchemaVersion = 2

const (
	DefaultProxyPort uint16 = 10088
	DefaultLocalPort uint16 = 10087
)

// Config is the persisted configuration schema v2.
type Config struct {
	Version  int           `json:"version"`
	Revision uint64        `json:"revision"`
	ModeA    ModeAConfig   `json:"mode_a"`
	ModeB    ModeBConfig   `json:"mode_b"`
	Platform PlatformConfig `json:"platform"`
}

type ModeAConfig struct {
	Enabled            bool   `json:"enabled"`
	RulesText          string `json:"rules_text"`
	InjectCORS         bool   `json:"inject_cors"`
	SystemProxyEnabled bool   `json:"system_proxy_enabled"`
	ProxyPort          uint16 `json:"proxy_port"`
}

type ModeBConfig struct {
	Enabled    bool   `json:"enabled"`
	RulesText  string `json:"rules_text"`
	InjectCORS bool   `json:"inject_cors"`
	LocalPort  uint16 `json:"local_port"`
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
	Mode        string   `json:"mode"`
	Line        int      `json:"line"`
	ColumnStart int      `json:"column_start"`
	ColumnEnd   int      `json:"column_end"`
	Severity    Severity `json:"severity"`
	Code        string   `json:"code"`
	Message     string   `json:"message"`
	RelatedLine int      `json:"related_line,omitempty"`
}

// DefaultConfig returns first-run defaults (A off proxy_port 10088, B on local_port 10087).
func DefaultConfig() Config {
	return Config{
		Version:  SchemaVersion,
		Revision: 1,
		ModeA: ModeAConfig{
			Enabled:            false,
			RulesText:          "# 后端  HTTPS入口\n# https://openai.com  https://custom-api.example.com\n",
			InjectCORS:         true,
			SystemProxyEnabled: true,
			ProxyPort:          DefaultProxyPort,
		},
		ModeB: ModeBConfig{
			Enabled:    true,
			RulesText:  "# 后端  本地入口\n# https://openai.com  127.0.0.1:10087/openai\n# https://baidu.com  127.0.0.1:10087/baidu\n",
			InjectCORS: true,
			LocalPort:  DefaultLocalPort,
		},
		Platform: PlatformConfig{LaunchAtLogin: false},
	}
}

// FillDefaults patches missing/zero fields after load (e.g. legacy v2 without proxy_port).
func FillDefaults(c *Config) {
	if c.ModeA.ProxyPort == 0 {
		c.ModeA.ProxyPort = DefaultProxyPort
	}
}
