//go:build !darwin

package cert

// DefaultTrust returns an in-memory trust store on non-Darwin platforms
// until the Windows CryptoAPI adapter is wired.
func DefaultTrust(caDir string) TrustManager {
	_ = caDir
	return NewMemoryTrust()
}
