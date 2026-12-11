//go:build !darwin && !windows

package sysproxy

func DefaultAdapter() Adapter {
	return NewFakeAdapter(Snapshot{})
}
