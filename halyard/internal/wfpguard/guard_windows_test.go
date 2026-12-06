//go:build windows

package wfpguard

import (
	"net"
	"os"
	"testing"
	"time"
)

func reach() bool {
	c, err := net.DialTimeout("tcp", "1.1.1.1:443", 3*time.Second)
	if err == nil {
		c.Close()
	}
	return err == nil
}

// Installs the real persistent guard, checks that this (non-Halyard)
// process is cut off and loopback still works, and removes it. It briefly
// takes the machine offline, so it runs only when asked (CI sets the
// variable on its throwaway runner).
func TestInstallBlocksAndRemoveRestores(t *testing.T) {
	if os.Getenv("HALYARD_WFP_TEST") != "1" {
		t.Skip("set HALYARD_WFP_TEST=1 to run (takes this machine offline for a few seconds)")
	}
	if !reach() {
		t.Skip("no internet before the test")
	}
	t.Cleanup(func() { Remove() })
	if err := Install(); err != nil {
		t.Fatal(err)
	}
	if !Installed() {
		t.Fatal("Installed() false after Install")
	}
	// Install twice: replaces in one transaction, no duplicates or errors.
	if err := Install(); err != nil {
		t.Fatalf("second Install: %v", err)
	}
	if reach() {
		t.Fatal("a process that is not a Halyard service reached the internet through the guard")
	}
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	go func() {
		if c, err := l.Accept(); err == nil {
			c.Close()
		}
	}()
	if c, err := net.DialTimeout("tcp", l.Addr().String(), 3*time.Second); err != nil {
		t.Fatalf("loopback blocked: %v", err)
	} else {
		c.Close()
	}
	if err := Remove(); err != nil {
		t.Fatal(err)
	}
	if Installed() {
		t.Fatal("Installed() true after Remove")
	}
	if !reach() {
		t.Fatal("still offline after Remove")
	}
	if err := Remove(); err != nil {
		t.Fatalf("Remove on a clean system: %v", err)
	}
}
