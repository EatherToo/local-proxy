package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"syscall"
	"time"

	"flashproxy.app/flashproxy/internal/platform"
	"flashproxy.app/flashproxy/internal/recovery"
	"flashproxy.app/flashproxy/internal/sysproxy"
)

func main() {
	dataDir := flag.String("data-dir", "", "data directory")
	flag.Parse()
	dir, err := platform.ResolveDataDir(*dataDir)
	if err != nil {
		fmt.Fprintf(os.Stderr, "%v\n", err)
		os.Exit(1)
	}
	leasePath := recovery.LeasePath(platform.RunDir(dir))
	journalPath := filepath.Join(dir, "recovery", "journal.json")

	fmt.Println("flashproxy-recovery watching", leasePath)
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			lease, err := recovery.ReadLease(leasePath)
			if err != nil {
				continue
			}
			if !pidAlive(lease.KernelPID) {
				j, err := sysproxy.OpenJournal(journalPath)
				if err != nil || j.Phase == "idle" || j.Phase == "restored" {
					continue
				}
				tx := &sysproxy.Transaction{Adapter: sysproxy.DefaultAdapter(), Journal: j}
				res, err := tx.Restore(context.Background())
				fmt.Printf("recovery restore status=%s err=%v\n", res.Status, err)
			}
		}
	}
}

func pidAlive(pid int) bool {
	if pid <= 0 {
		return false
	}
	p, err := os.FindProcess(pid)
	if err != nil {
		return false
	}
	err = p.Signal(syscall.Signal(0))
	return err == nil
}
