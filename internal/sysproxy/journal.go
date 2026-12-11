package sysproxy

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
	"time"
)

type JournalRecord struct {
	Seq        uint64          `json:"seq"`
	Kind       string          `json:"kind"`
	Time       string          `json:"time"`
	Generation uint64          `json:"generation"`
	Payload    json.RawMessage `json:"payload"`
}

type Journal struct {
	Path       string          `json:"-"`
	mu         sync.Mutex      `json:"-"`
	Seq        uint64          `json:"seq"`
	Before     Snapshot        `json:"before"`
	Plan       Plan            `json:"plan"`
	Phase      string          `json:"phase"`
	Generation uint64          `json:"generation"`
	Records    []JournalRecord `json:"records"`
}

func OpenJournal(path string) (*Journal, error) {
	j := &Journal{Path: path, Phase: "idle"}
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return j, nil
		}
		return nil, err
	}
	if err := json.Unmarshal(data, j); err != nil {
		return nil, err
	}
	j.Path = path
	return j, nil
}

func (j *Journal) append(kind string, payload any) error {
	j.mu.Lock()
	defer j.mu.Unlock()
	j.Seq++
	b, _ := json.Marshal(payload)
	j.Records = append(j.Records, JournalRecord{
		Seq: j.Seq, Kind: kind, Time: time.Now().UTC().Format(time.RFC3339),
		Generation: j.Generation, Payload: b,
	})
	return j.flushLocked()
}

func (j *Journal) flushLocked() error {
	if err := os.MkdirAll(filepath.Dir(j.Path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(j, "", "  ")
	if err != nil {
		return err
	}
	tmp := j.Path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	f, err := os.OpenFile(tmp, os.O_RDWR, 0)
	if err == nil {
		_ = f.Sync()
		_ = f.Close()
	}
	return os.Rename(tmp, j.Path)
}

func (j *Journal) Prepare(before Snapshot, plan Plan, gen uint64) error {
	j.mu.Lock()
	j.Before = before
	j.Plan = plan
	j.Generation = gen
	j.Phase = "prepared"
	j.mu.Unlock()
	return j.append("prepared", map[string]any{"phase": "prepared"})
}

func (j *Journal) StepIntent(step Step) error {
	j.mu.Lock()
	j.Phase = "applying"
	j.mu.Unlock()
	return j.append("step_intent", step)
}

func (j *Journal) StepVerified(step Step) error {
	return j.append("step_verified", step)
}

func (j *Journal) MarkActive() error {
	j.mu.Lock()
	j.Phase = "active"
	j.mu.Unlock()
	return j.append("active", map[string]string{"phase": "active"})
}

func (j *Journal) RestoreIntent() error {
	j.mu.Lock()
	j.Phase = "restoring"
	j.mu.Unlock()
	return j.append("restore_intent", map[string]string{"phase": "restoring"})
}

func (j *Journal) MarkRestored() error {
	j.mu.Lock()
	j.Phase = "restored"
	j.mu.Unlock()
	return j.append("restored", map[string]string{"phase": "restored"})
}

func (j *Journal) MarkRecoveryRequired() error {
	j.mu.Lock()
	j.Phase = "recovery_required"
	j.mu.Unlock()
	return j.append("recovery_required", map[string]string{"phase": "recovery_required"})
}
