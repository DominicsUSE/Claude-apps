package keystore

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestRoundTripAndPermissions(t *testing.T) {
	skipUnlessService(t)
	dir := filepath.Join(t.TempDir(), "ks")
	s, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.Get("device"); err != ErrNotFound {
		t.Fatalf("want ErrNotFound, got %v", err)
	}
	if err := s.Put("device", []byte("secret-bytes")); err != nil {
		t.Fatal(err)
	}
	got, err := s.Get("device")
	if err != nil || string(got) != "secret-bytes" {
		t.Fatalf("got %q %v", got, err)
	}
	if runtime.GOOS != "windows" {
		st, _ := os.Stat(filepath.Join(dir, "device.secret"))
		if st.Mode().Perm() != 0o600 {
			t.Fatalf("secret file mode %v", st.Mode().Perm())
		}
	}
	if _, err := s.Get("../etc/passwd"); err == nil {
		t.Fatal("path traversal accepted")
	}
	if err := s.Delete("device"); err != nil {
		t.Fatal(err)
	}
	if _, err := s.Get("device"); err != ErrNotFound {
		t.Fatal("not deleted")
	}
}
