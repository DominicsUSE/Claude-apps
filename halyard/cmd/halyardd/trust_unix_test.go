//go:build !windows

package main

import (
	"os"
	"path/filepath"
	"testing"
)

// halyard.json picks the control plane and the keys lists must be signed
// with, so a copy any other user can write must be ignored.
func TestTrustedFile(t *testing.T) {
	p := filepath.Join(t.TempDir(), "halyard.json")
	if err := os.WriteFile(p, []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	if os.Getuid() != 0 {
		if trustedFile(p) {
			t.Fatal("file owned by a normal user trusted")
		}
		return
	}
	if !trustedFile(p) {
		t.Fatal("root-owned 0644 file not trusted")
	}
	for _, mode := range []os.FileMode{0o666, 0o664, 0o646} {
		os.Chmod(p, mode)
		if trustedFile(p) {
			t.Fatalf("mode %o trusted", mode)
		}
	}
	os.Chmod(p, 0o644)
	if err := os.Chown(p, 65534, 65534); err == nil && trustedFile(p) {
		t.Fatal("file owned by nobody trusted")
	}
	if trustedFile(p + ".missing") {
		t.Fatal("missing file trusted")
	}
}
