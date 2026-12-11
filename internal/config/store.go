package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

var (
	ErrRevisionConflict = errors.New("revision_conflict")
	ErrConfigCorrupt    = errors.New("config_corrupt")
)

type Store struct {
	Path string
}

func (s *Store) Load() (Config, error) {
	data, err := os.ReadFile(s.Path)
	if err != nil {
		if os.IsNotExist(err) {
			return Config{}, err
		}
		return Config{}, err
	}
	var c Config
	if err := json.Unmarshal(data, &c); err != nil {
		return Config{}, fmt.Errorf("%w: %v", ErrConfigCorrupt, err)
	}
	if c.Version != SchemaVersion {
		return Config{}, fmt.Errorf("%w: unsupported version %d", ErrConfigCorrupt, c.Version)
	}
	FillDefaults(&c)
	return c, nil
}

// LoadOrCreate loads config or creates default if missing. Corrupt files are not overwritten.
func (s *Store) LoadOrCreate() (Config, error) {
	c, err := s.Load()
	if err == nil {
		return c, nil
	}
	if !os.IsNotExist(err) {
		return Config{}, err
	}
	c = DefaultConfig()
	if err := s.Commit(c); err != nil {
		return Config{}, err
	}
	return c, nil
}

func (s *Store) Commit(c Config) error {
	if err := os.MkdirAll(filepath.Dir(s.Path), 0o700); err != nil {
		return err
	}
	data, err := json.MarshalIndent(c, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.Path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.Path)
}

// ConditionalCommit writes only if baseRevision matches current on disk (or file missing and base==0).
func (s *Store) ConditionalCommit(baseRevision uint64, c Config) error {
	cur, err := s.Load()
	if err != nil {
		if os.IsNotExist(err) {
			if baseRevision != 0 {
				return ErrRevisionConflict
			}
		} else {
			return err
		}
	} else if cur.Revision != baseRevision {
		return ErrRevisionConflict
	}
	return s.Commit(c)
}
