package recovery

import (
	"encoding/json"
	"os"
	"path/filepath"
	"time"
)

// Lease is a heartbeat file shared between kernel and recovery daemon.
type Lease struct {
	InstanceID   string `json:"instance_id"`
	KernelPID    int    `json:"kernel_pid"`
	Generation   uint64 `json:"generation"`
	UpdatedAt    string `json:"updated_at"`
	ControlPort  int    `json:"control_port"`
	JournalPath  string `json:"journal_path"`
}

func LeasePath(runDir string) string {
	return filepath.Join(runDir, "recovery.lease")
}

func WriteLease(path string, l Lease) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	l.UpdatedAt = time.Now().UTC().Format(time.RFC3339)
	data, err := json.MarshalIndent(l, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func ReadLease(path string) (Lease, error) {
	var l Lease
	data, err := os.ReadFile(path)
	if err != nil {
		return l, err
	}
	err = json.Unmarshal(data, &l)
	return l, err
}
