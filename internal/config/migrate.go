package config

import "encoding/json"

// MigrateV1 converts legacy v1 configs (global inject_cors) into v2.
func MigrateV1(raw []byte) (Config, error) {
	var legacy struct {
		Version     int             `json:"version"`
		Revision    uint64          `json:"revision"`
		InjectCORS  *bool           `json:"inject_cors"`
		ModeA       json.RawMessage `json:"mode_a"`
		ModeB       json.RawMessage `json:"mode_b"`
		Platform    json.RawMessage `json:"platform"`
		RuleGroups  json.RawMessage `json:"rule_groups"`
	}
	if err := json.Unmarshal(raw, &legacy); err != nil {
		return Config{}, err
	}
	if legacy.Version == SchemaVersion {
		var c Config
		if err := json.Unmarshal(raw, &c); err != nil {
			return Config{}, err
		}
		FillDefaults(&c)
		return c, nil
	}
	if legacy.Version != 1 {
		return Config{}, ErrConfigCorrupt
	}
	c := DefaultConfig()
	if legacy.Revision > 0 {
		c.Revision = legacy.Revision + 1
	}
	_ = json.Unmarshal(legacy.ModeA, &c.ModeA)
	_ = json.Unmarshal(legacy.ModeB, &c.ModeB)
	_ = json.Unmarshal(legacy.Platform, &c.Platform)
	if legacy.InjectCORS != nil {
		c.ModeA.InjectCORS = *legacy.InjectCORS
		c.ModeB.InjectCORS = *legacy.InjectCORS
	}
	c.Version = SchemaVersion
	FillDefaults(&c)
	return c, nil
}
