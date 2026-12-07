//go:build windows

package ipc

import "testing"

// The pipe-server check compares against the PID the Service Control
// Manager reports. It must find a running service's process with the rights
// any user has, and return 0 (never a valid PID to match) otherwise.
func TestServicePID(t *testing.T) {
	if pid := servicePID("EventLog"); pid == 0 {
		t.Fatal("no PID for the running EventLog service")
	}
	if pid := servicePID("HalyardNoSuchService"); pid != 0 {
		t.Fatalf("PID %d for a service that does not exist", pid)
	}
}
