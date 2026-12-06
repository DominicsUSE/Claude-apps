//go:build !windows

package main

import (
	"os"
	"syscall"
)

func secureStateDir(dir string) error {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	return os.Chmod(dir, 0o755) // world-readable, root-writable
}

// trustedFile reports whether path is owned by root and writable by no one else.
func trustedFile(path string) bool {
	st, err := os.Stat(path)
	if err != nil {
		return false
	}
	sys, ok := st.Sys().(*syscall.Stat_t)
	return ok && sys.Uid == 0 && st.Mode().Perm()&0o022 == 0
}
