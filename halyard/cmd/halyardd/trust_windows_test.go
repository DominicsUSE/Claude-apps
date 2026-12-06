//go:build windows

package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"golang.org/x/sys/windows"
)

// A folder created in advance by someone else ends up owned by
// Administrators with Halyard's ACL; a junction is refused.
func TestSecureStateDirTakesOwnership(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Halyard")
	if err := os.Mkdir(dir, 0o777); err != nil {
		t.Fatal(err)
	}
	if err := secureStateDir(dir); err != nil {
		t.Skipf("needs administrator rights: %v", err)
	}
	sd, err := windows.GetNamedSecurityInfo(dir, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION)
	if err != nil {
		t.Fatal(err)
	}
	owner, _, _ := sd.Owner()
	if !owner.IsWellKnown(windows.WinBuiltinAdministratorsSid) {
		t.Fatalf("owner is %v", owner)
	}

	target := t.TempDir()
	link := filepath.Join(t.TempDir(), "Halyard")
	if out, err := exec.Command("cmd", "/c", "mklink", "/J", link, target).CombinedOutput(); err != nil {
		t.Skipf("mklink: %v %s", err, out)
	}
	if err := secureStateDir(link); err == nil {
		t.Fatal("a junction was accepted as the state folder")
	}
}
