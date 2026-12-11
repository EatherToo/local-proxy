package sysproxy

import "context"

// WatchProxyChanges is a helper for adapters that support Watch.
func WatchProxyChanges(ctx context.Context, a Adapter) (<-chan Change, error) {
	return a.Watch(ctx)
}
