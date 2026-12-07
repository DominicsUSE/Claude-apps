//go:build windows

package main

import (
	"context"
	"fmt"
	"os"
	"testing"
	"time"

	"github.com/Microsoft/go-winio"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
)

// While another process holds the pipe name, the service waits instead of
// exiting (which would drop its kill switch), and takes the name once it is
// free (red team C2-4).
func TestListenIPCWaitsForSquattedPipe(t *testing.T) {
	old := ipc.Path
	ipc.Path = fmt.Sprintf(`\\.\pipe\halyard-test-%d`, os.Getpid())
	t.Cleanup(func() { ipc.Path = old })
	squat, err := winio.ListenPipe(ipc.Path, nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	go func() { time.Sleep(1500 * time.Millisecond); squat.Close() }()
	start := time.Now()
	l, err := listenIPC(ctx)
	if err != nil {
		t.Fatalf("gave up: %v", err)
	}
	l.Close()
	if time.Since(start) < time.Second {
		t.Fatal("took the name while it was still held")
	}
}
