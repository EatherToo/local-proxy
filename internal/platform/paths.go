package platform

import (
	"os"
	"path/filepath"
	"runtime"
)

const AppDirName = "LocalProxy"

// DataDir returns the per-user application data directory.
func DataDir() (string, error) {
	switch runtime.GOOS {
	case "darwin":
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Application Support", AppDirName), nil
	case "windows":
		base := os.Getenv("LOCALAPPDATA")
		if base == "" {
			home, err := os.UserHomeDir()
			if err != nil {
				return "", err
			}
			base = filepath.Join(home, "AppData", "Local")
		}
		return filepath.Join(base, AppDirName), nil
	default:
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, ".local", "share", AppDirName), nil
	}
}

func LogDir() (string, error) {
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Logs", AppDirName), nil
	}
	base, err := DataDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(base, "logs"), nil
}

func RunDir(dataDir string) string {
	return filepath.Join(dataDir, "run")
}

func ConfigPath(dataDir string) string {
	return filepath.Join(dataDir, "config.json")
}

func DiscoveryPath(dataDir string) string {
	return filepath.Join(RunDir(dataDir), "discovery.json")
}

func EnsureDir(path string, perm os.FileMode) error {
	return os.MkdirAll(path, perm)
}
