package platform

import (
	"io"
	"os"
	"path/filepath"
	"runtime"
)

const AppDirName = "FlashProxy"

// legacyAppDirName is the pre-rename data directory; migrated into AppDirName when present.
const legacyAppDirName = "LocalProxy"

// DataDir returns the per-user application data directory.
func DataDir() (string, error) {
	return ResolveDataDir("")
}

// ResolveDataDir returns override when non-empty, otherwise the standard data
// directory. Always attempts LocalProxy → FlashProxy legacy migration into the
// resolved path (UI launches pass --data-dir and would otherwise skip migrate).
func ResolveDataDir(override string) (string, error) {
	dir := override
	if dir == "" {
		var err error
		dir, err = dataDirNamed(AppDirName)
		if err != nil {
			return "", err
		}
	}
	migrateLegacyDir(dir)
	return dir, nil
}

func dataDirNamed(name string) (string, error) {
	switch runtime.GOOS {
	case "darwin":
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, "Library", "Application Support", name), nil
	case "windows":
		base := os.Getenv("LOCALAPPDATA")
		if base == "" {
			home, err := os.UserHomeDir()
			if err != nil {
				return "", err
			}
			base = filepath.Join(home, "AppData", "Local")
		}
		return filepath.Join(base, name), nil
	default:
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		return filepath.Join(home, ".local", "share", name), nil
	}
}

func migrateLegacyDir(newDir string) {
	legacy, err := dataDirNamed(legacyAppDirName)
	if err != nil || legacy == newDir {
		return
	}
	stLegacy, err := os.Stat(legacy)
	if err != nil || !stLegacy.IsDir() {
		return
	}

	stNew, errNew := os.Stat(newDir)
	if os.IsNotExist(errNew) {
		_ = os.Rename(legacy, newDir)
		return
	}
	if errNew != nil || !stNew.IsDir() {
		return
	}

	// New dir already created (e.g. prefs/i18n): pull missing critical trees from legacy.
	_ = mergeLegacyInto(legacy, newDir)
}

func mergeLegacyInto(legacy, newDir string) error {
	entries, err := os.ReadDir(legacy)
	if err != nil {
		return err
	}
	for _, e := range entries {
		src := filepath.Join(legacy, e.Name())
		dst := filepath.Join(newDir, e.Name())
		if _, err := os.Stat(dst); err == nil {
			// Prefer legacy config/CA when new looks like a fresh stub.
			if e.Name() == "config.json" {
				if shouldReplaceConfig(dst, src) {
					_ = copyFile(src, dst)
				}
			}
			continue
		}
		if e.IsDir() {
			if err := copyDir(src, dst); err != nil {
				return err
			}
			continue
		}
		if err := copyFile(src, dst); err != nil {
			return err
		}
	}
	return nil
}

func shouldReplaceConfig(newPath, legacyPath string) bool {
	newInfo, err1 := os.Stat(newPath)
	legInfo, err2 := os.Stat(legacyPath)
	if err1 != nil || err2 != nil {
		return false
	}
	// Fresh default configs are typically much smaller than a migrated user config.
	return newInfo.Size() < legInfo.Size()
}

func copyDir(src, dst string) error {
	if err := os.MkdirAll(dst, 0o700); err != nil {
		return err
	}
	entries, err := os.ReadDir(src)
	if err != nil {
		return err
	}
	for _, e := range entries {
		s := filepath.Join(src, e.Name())
		d := filepath.Join(dst, e.Name())
		if e.IsDir() {
			if err := copyDir(s, d); err != nil {
				return err
			}
			continue
		}
		if err := copyFile(s, d); err != nil {
			return err
		}
	}
	return nil
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	info, err := in.Stat()
	if err != nil {
		return err
	}
	out, err := os.OpenFile(dst, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, info.Mode())
	if err != nil {
		return err
	}
	defer out.Close()
	_, err = io.Copy(out, in)
	return err
}

func LogDir() (string, error) {
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", err
		}
		dir := filepath.Join(home, "Library", "Logs", AppDirName)
		legacy := filepath.Join(home, "Library", "Logs", legacyAppDirName)
		if _, err := os.Stat(dir); os.IsNotExist(err) {
			if st, err := os.Stat(legacy); err == nil && st.IsDir() {
				_ = os.Rename(legacy, dir)
			}
		}
		return dir, nil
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
