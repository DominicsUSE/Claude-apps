//go:build !windows

package keystore

import (
	"fmt"
	"os"
)

func secureDir(dir string) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(dir, 0o700); err != nil {
		return err
	}
	st, err := os.Stat(dir)
	if err != nil {
		return err
	}
	if st.Mode().Perm()&0o077 != 0 {
		return fmt.Errorf("keystore %s is accessible to other users", dir)
	}
	return nil
}

// On Linux the protection is the root-only directory and file mode; the
// filesystem (ideally full-disk encrypted) holds the bytes as-is.
func protect(b []byte) ([]byte, error)   { return append([]byte(nil), b...), nil }
func unprotect(b []byte) ([]byte, error) { return b, nil }
