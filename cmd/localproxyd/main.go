package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"

	"localproxy.app/localproxy/internal/app"
	"localproxy.app/localproxy/internal/control"
	"localproxy.app/localproxy/internal/platform"
)

func main() {
	dataDir := flag.String("data-dir", "", "override data directory")
	flag.Parse()

	dir := *dataDir
	if dir == "" {
		var err error
		dir, err = platform.DataDir()
		if err != nil {
			fmt.Fprintf(os.Stderr, "data dir: %v\n", err)
			os.Exit(1)
		}
	}
	coord, err := app.NewCoordinator(dir)
	if err != nil {
		fmt.Fprintf(os.Stderr, "coordinator: %v\n", err)
		os.Exit(1)
	}
	srv := control.NewServer(coord)
	if err := srv.Start(); err != nil {
		fmt.Fprintf(os.Stderr, "control: %v\n", err)
		os.Exit(1)
	}
	srv.SetPID(os.Getpid())

	// Autostart enabled modes from config intent
	ctx := context.Background()
	if coord.Config.ModeB.Enabled {
		_ = coord.StartModeB(ctx)
	}
	// Mode A with system proxy requires trusted CA — skip auto unless already trusted
	if coord.Config.ModeA.Enabled && !coord.Config.ModeA.SystemProxyEnabled {
		_ = coord.StartModeA(ctx)
	}

	fmt.Printf("localproxyd started instance=%s control=127.0.0.1:%d\n", coord.InstanceID(), srv.Port)

	ch := make(chan os.Signal, 1)
	signal.Notify(ch, syscall.SIGINT, syscall.SIGTERM)
	select {
	case <-ch:
	case <-srv.Done():
	}
	shCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	_ = coord.Quit(shCtx)
	_ = srv.Shutdown(shCtx)
}
