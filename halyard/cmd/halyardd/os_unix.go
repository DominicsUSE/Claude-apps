//go:build !windows

package main

import (
	"context"
	"os"
	"os/signal"
	"syscall"
)

func defaultStateDir() string { return "/var/lib/halyard" }

func platformMain() (bool, error) { return false, nil }

func signalContext() (context.Context, context.CancelFunc) {
	return signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
}
