package router

import (
	"crypto/sha256"
	"encoding/hex"
)

// RuleID is SHA-256 hex of mode+entry key (backend excluded).
func RuleID(mode, entryKey string) string {
	sum := sha256.Sum256([]byte(mode + "\x00" + entryKey))
	return hex.EncodeToString(sum[:])
}
