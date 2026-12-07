//go:build windows

package main

import (
	"fmt"
	"io/fs"
	"os"
	"path/filepath"

	"golang.org/x/sys/windows"
)

// The state folder must not inherit ProgramData's ACL, which lets every
// user create files: a planted halyard.json could point the service at
// another control plane and signing key. SYSTEM and Administrators get full
// control; users may only read (the keys live in a SYSTEM-only subfolder).
const stateDirSDDL = "D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;FRFX;;;BU)"

// A user could also create the folder before Halyard is installed. Then the
// user owns it (an owner can always rewrite the ACL), or it is a junction
// to a folder of the user's choosing. So: refuse a reparse point, and take
// ownership for Administrators along with the ACL.
func secureStateDir(dir string) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if err := notReparsePoint(dir); err != nil {
		return err
	}
	sd, err := windows.SecurityDescriptorFromString(stateDirSDDL)
	if err != nil {
		return err
	}
	dacl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	admins, err := windows.CreateWellKnownSid(windows.WinBuiltinAdministratorsSid)
	if err != nil {
		return err
	}
	return windows.SetNamedSecurityInfo(dir, windows.SE_FILE_OBJECT,
		windows.OWNER_SECURITY_INFORMATION|windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION,
		admins, nil, dacl, nil)
}

// removeUntrusted deletes everything in the state folder that neither
// SYSTEM nor Administrators owns, and every junction or link in it. Such
// entries can only have been planted before the folder was secured (a
// user could, for example, leave a control-addrs.json that opens the kill
// switch to an address of their choosing). This includes the key store's
// secrets folder: a planted, unreadable ipc-identity.secret would stop the
// service from starting, and its planter could keep rewriting it. Keys the
// service wrote are owned by SYSTEM and stay. Nothing below a link is
// touched.
func removeUntrusted(dir string, logf func(string, ...any)) error {
	return filepath.WalkDir(dir, func(path string, e fs.DirEntry, err error) error {
		if err != nil || path == dir {
			return err
		}
		link := notReparsePoint(path) != nil
		if !link && trustedFile(path) {
			return nil
		}
		logf("removing %s: planted before the state folder was secured (not owned by SYSTEM or Administrators, or a link)", path)
		if e.IsDir() && !link {
			if err := os.RemoveAll(path); err != nil {
				return err
			}
			return fs.SkipDir
		}
		return os.Remove(path)
	})
}

func notReparsePoint(path string) error {
	p, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return err
	}
	a, err := windows.GetFileAttributes(p)
	if err != nil {
		return err
	}
	if a&windows.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
		return fmt.Errorf("%s is a junction or link; remove it and restart the service", path)
	}
	return nil
}

// trustedFile reports whether path is owned by SYSTEM or Administrators,
// i.e. was written by the installer or an administrator.
func trustedFile(path string) bool {
	sd, err := windows.GetNamedSecurityInfo(path, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION)
	if err != nil {
		return false
	}
	owner, _, err := sd.Owner()
	if err != nil {
		return false
	}
	return owner.IsWellKnown(windows.WinLocalSystemSid) || owner.IsWellKnown(windows.WinBuiltinAdministratorsSid)
}
