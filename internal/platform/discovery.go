package platform

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"time"
)

const ProtocolVersion = 1

// Discovery is published after the control plane binds.
type Discovery struct {
	ProtocolVersion  int    `json:"protocol_version"`
	InstanceID       string `json:"instance_id"`
	PID              int    `json:"pid"`
	ProcessStartTime string `json:"process_start_time"`
	Port             int    `json:"port"`
	Token            string `json:"token"`
}

func NewSessionToken() (string, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(b), nil
}

func NewInstanceID() (string, error) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return fmt.Sprintf("%x", b), nil
}

// PublishDiscovery writes discovery.json atomically with restrictive permissions.
func PublishDiscovery(path string, d Discovery) error {
	if err := EnsureDir(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(d, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func LoadDiscovery(path string) (Discovery, error) {
	var d Discovery
	data, err := os.ReadFile(path)
	if err != nil {
		return d, err
	}
	if err := json.Unmarshal(data, &d); err != nil {
		return d, err
	}
	return d, nil
}

func RemoveDiscovery(path string) error {
	err := os.Remove(path)
	if os.IsNotExist(err) {
		return nil
	}
	return err
}

func NowUTC() string {
	return time.Now().UTC().Format(time.RFC3339)
}
