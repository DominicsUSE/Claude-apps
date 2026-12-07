//go:build !windows

package ipc

import (
	"os"
	"path/filepath"
	"testing"
)

func TestTrustedKeyUnix(t *testing.T) {
	if os.Geteuid() != 0 {
		t.Skip("needs root to create root-owned files")
	}
	dir := t.TempDir()
	os.Chmod(dir, 0o755)
	f := filepath.Join(dir, "ipc.pub")
	os.WriteFile(f, []byte("x"), 0o644)
	if !trustedKey(f) {
		t.Fatal("root-owned key refused")
	}
	os.Chmod(f, 0o666)
	if trustedKey(f) {
		t.Fatal("world-writable key accepted")
	}
	os.Chmod(f, 0o644)
	os.Chmod(dir, 0o777)
	if trustedKey(f) {
		t.Fatal("key in a world-writable folder accepted")
	}
	os.Chmod(dir, 0o755)
	os.Chown(f, 65534, 65534)
	if trustedKey(f) {
		t.Fatal("key owned by nobody accepted")
	}
	l := filepath.Join(dir, "link.pub")
	os.Symlink(f, l)
	if trustedKey(l) {
		t.Fatal("symlink accepted")
	}
}
