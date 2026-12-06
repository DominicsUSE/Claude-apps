//go:build windows

package keystore

import (
	"bytes"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"golang.org/x/sys/windows"
)

func isSystem() bool {
	u, err := windows.GetCurrentProcessToken().GetTokenUser()
	return err == nil && u.User.Sid.String() == "S-1-5-18"
}

// The store lives in a folder only LocalSystem may open; outside the
// service (as in CI, an elevated admin) the round-trip test cannot run.
func skipUnlessService(t *testing.T) {
	if !isSystem() {
		t.Skip("store folder is SYSTEM-only; covered by TestSecureDirDeniesOthers and TestDPAPIRoundTrip")
	}
}

func TestDPAPIRoundTrip(t *testing.T) {
	in := []byte("device private key")
	blob, err := protect(in)
	if err != nil {
		t.Fatal(err)
	}
	if bytes.Contains(blob, in) {
		t.Fatal("plaintext visible in protected blob")
	}
	out, err := unprotect(blob)
	if err != nil || !bytes.Equal(out, in) {
		t.Fatalf("unprotect: %q %v", out, err)
	}
	blob[len(blob)-1] ^= 1
	if _, err := unprotect(blob); err == nil {
		t.Fatal("tampered blob accepted")
	}
}

func TestSecureDirDeniesOthers(t *testing.T) {
	if isSystem() {
		t.Skip("running as SYSTEM")
	}
	dir := filepath.Join(t.TempDir(), "ks")
	if err := secureDir(dir); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { // the creating user still owns it, so it may reset the DACL
		sd, _ := windows.SecurityDescriptorFromString("D:(A;OICI;GA;;;WD)")
		dacl, _, _ := sd.DACL()
		windows.SetNamedSecurityInfo(dir, windows.SE_FILE_OBJECT, windows.DACL_SECURITY_INFORMATION, nil, nil, dacl, nil)
	})
	err := os.WriteFile(filepath.Join(dir, "x"), []byte("x"), 0o600)
	if !errors.Is(err, os.ErrPermission) {
		t.Fatalf("a non-SYSTEM process could write to the key folder: %v", err)
	}
}
