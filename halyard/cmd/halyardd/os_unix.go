//go:build !windows

package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/signal"
	"syscall"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
)

func defaultStateDir() string { return "/var/lib/halyard" }

// platformMain handles `halyardd recover`: the way out when the kill switch
// ("always") keeps traffic blocked with the service stopped or broken. It
// removes Halyard's firewall tables, routes and interface and restores DNS.
func platformMain() (bool, error) {
	if len(os.Args) == 2 && os.Args[1] == "recover" {
		if os.Geteuid() != 0 {
			return true, errors.New("recover needs root")
		}
		tunnel.Recover(defaultStateDir())
		fmt.Println("Halyard firewall rules, routes and DNS changes removed. Traffic is no longer protected.")
		return true, nil
	}
	return false, nil
}

func signalContext() (context.Context, context.CancelFunc) {
	return signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
}
