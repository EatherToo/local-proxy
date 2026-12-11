package recovery

import (
	"path/filepath"
	"testing"
)

func TestWriteReadLease(t *testing.T) {
	dir := t.TempDir()
	path := LeasePath(dir)
	l := Lease{InstanceID: "abc", KernelPID: 42, Generation: 1, ControlPort: 9, JournalPath: "j"}
	if err := WriteLease(path, l); err != nil {
		t.Fatal(err)
	}
	got, err := ReadLease(path)
	if err != nil {
		t.Fatal(err)
	}
	if got.InstanceID != "abc" || got.KernelPID != 42 || got.Generation != 1 {
		t.Fatalf("got %+v", got)
	}
	_ = filepath.Base(path)
}
