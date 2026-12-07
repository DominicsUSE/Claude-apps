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

// Entries planted in the state folder before it was secured are removed:
// a junction (without touching what it points to) and, where this account
// can make one, a file owned by an ordinary user.
func TestRemoveUntrustedPlantedEntries(t *testing.T) {
	dir := t.TempDir()
	keep := filepath.Join(dir, "settings.json")
	if err := os.WriteFile(keep, []byte("{}"), 0o600); err != nil {
		t.Fatal(err)
	}
	if !trustedFile(keep) {
		t.Skip("files this account creates are not owned by Administrators (not elevated)")
	}
	target := t.TempDir()
	victim := filepath.Join(target, "important")
	os.WriteFile(victim, []byte("x"), 0o600)
	if out, err := exec.Command("cmd", "/c", "mklink", "/J", filepath.Join(dir, "planted"), target).CombinedOutput(); err != nil {
		t.Skipf("mklink: %v %s", err, out)
	}
	userOwned := filepath.Join(dir, "control-addrs.json")
	os.WriteFile(userOwned, []byte(`["198.51.100.1:443"]`), 0o600)
	users, _ := windows.CreateWellKnownSid(windows.WinBuiltinUsersSid)
	madeUserOwned := windows.SetNamedSecurityInfo(userOwned, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION, users, nil, nil, nil) == nil
	// The same inside the key store's folder.
	os.Mkdir(filepath.Join(dir, "secrets"), 0o700)
	keepSecret := filepath.Join(dir, "secrets", "device.secret")
	os.WriteFile(keepSecret, []byte("x"), 0o600)
	plantedSecret := filepath.Join(dir, "secrets", "ipc-identity.secret")
	os.WriteFile(plantedSecret, []byte("garbage"), 0o600)
	windows.SetNamedSecurityInfo(plantedSecret, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION, users, nil, nil, nil)
	if err := removeUntrusted(dir, t.Logf); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(filepath.Join(dir, "planted")); !os.IsNotExist(err) {
		t.Error("junction left in place")
	}
	if _, err := os.Stat(victim); err != nil {
		t.Error("removed what the junction pointed to")
	}
	for _, f := range []string{keep, keepSecret} {
		if _, err := os.Stat(f); err != nil {
			t.Errorf("removed %s, which Administrators own", f)
		}
	}
	if madeUserOwned {
		if _, err := os.Stat(userOwned); !os.IsNotExist(err) {
			t.Error("user-owned file left in place")
		}
		if _, err := os.Stat(plantedSecret); !os.IsNotExist(err) {
			t.Error("user-owned file in secrets left in place")
		}
	} else {
		t.Log("could not hand a file to Users (needs SeRestorePrivilege); junction case only")
	}
}

// A file owned by Administrators that ordinary users may still write (for
// example created by the installer inside a folder a user made beforehand)
// is not trusted (red team C-1).
func TestTrustedFileChecksWriteAccess(t *testing.T) {
	dir := t.TempDir()
	f := filepath.Join(dir, "halyard.json")
	if err := os.WriteFile(f, []byte("{}"), 0o600); err != nil {
		t.Fatal(err)
	}
	set := func(sddl string) {
		sd, err := windows.SecurityDescriptorFromString(sddl)
		if err != nil {
			t.Fatal(err)
		}
		dacl, _, _ := sd.DACL()
		if err := windows.SetNamedSecurityInfo(f, windows.SE_FILE_OBJECT,
			windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION, nil, nil, dacl, nil); err != nil {
			t.Fatal(err)
		}
	}
	set("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;BU)")
	if !trustedFile(f) {
		t.Skip("files this account creates are not owned by Administrators (not elevated)")
	}
	set("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FRFW;;;BU)")
	if trustedFile(f) {
		t.Fatal("a file ordinary users can write was trusted")
	}
	set("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FA;;;WD)")
	if trustedFile(f) {
		t.Fatal("a file everyone can write was trusted")
	}
	// A conditional allow entry (red team H-2): its layout differs from a
	// plain allow, so it must not be skipped as harmless.
	set(`D:P(A;;FA;;;SY)(A;;FA;;;BA)(XA;;FA;;;BU;(Exists WIN://SYSAPPID))`)
	if trustedFile(f) {
		t.Fatal("a file with a conditional allow entry for users was trusted")
	}
	set("D:P(D;;FA;;;BG)(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;BU)")
	if !trustedFile(f) {
		t.Fatal("a deny entry made the file untrusted")
	}
}
