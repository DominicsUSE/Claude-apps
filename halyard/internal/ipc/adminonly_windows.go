//go:build windows

package ipc

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

// Rights that let someone change a file's content, replace or delete it, or
// add entries to a folder.
const writeRights = windows.FILE_WRITE_DATA | windows.FILE_APPEND_DATA | windows.FILE_WRITE_EA |
	0x40 /* FILE_DELETE_CHILD */ | windows.DELETE | windows.WRITE_DAC | windows.WRITE_OWNER |
	windows.GENERIC_WRITE | windows.GENERIC_ALL

const inheritOnlyACE = 0x08

const (
	accessDeniedObjectACE         = 6
	accessDeniedCallbackACE       = 10
	accessDeniedCallbackObjectACE = 12
)

var trustedInstaller, _ = windows.StringToSid("S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464")

func privilegedSID(s *windows.SID) bool {
	return s.IsWellKnown(windows.WinLocalSystemSid) || s.IsWellKnown(windows.WinBuiltinAdministratorsSid) ||
		(trustedInstaller != nil && s.Equals(trustedInstaller))
}

// AdminOnly reports whether path is owned by SYSTEM or Administrators and
// nobody else may write it. Ownership alone does not show who wrote the
// content: a file an administrator created inside a folder an ordinary user
// made beforehand can carry an ACL that lets that user rewrite it.
func AdminOnly(path string) bool {
	sd, err := windows.GetNamedSecurityInfo(path, windows.SE_FILE_OBJECT,
		windows.OWNER_SECURITY_INFORMATION|windows.DACL_SECURITY_INFORMATION)
	if err != nil {
		return false
	}
	owner, _, err := sd.Owner()
	if err != nil || !(owner.IsWellKnown(windows.WinLocalSystemSid) || owner.IsWellKnown(windows.WinBuiltinAdministratorsSid)) {
		return false
	}
	dacl, _, err := sd.DACL()
	if err != nil || dacl == nil { // a NULL DACL grants everyone everything
		return false
	}
	for i := uint32(0); i < uint32(dacl.AceCount); i++ {
		var ace *windows.ACCESS_ALLOWED_ACE
		if windows.GetAce(dacl, i, &ace) != nil {
			return false
		}
		if ace.Header.AceFlags&inheritOnlyACE != 0 {
			continue
		}
		switch ace.Header.AceType {
		case windows.ACCESS_ALLOWED_ACE_TYPE:
		case windows.ACCESS_DENIED_ACE_TYPE, accessDeniedObjectACE, accessDeniedCallbackACE, accessDeniedCallbackObjectACE:
			continue // denying never lets anyone write
		default:
			// Object and conditional (callback) allow entries have another
			// layout; rather than parse them, refuse the file.
			return false
		}
		if uint32(ace.Mask)&writeRights == 0 {
			continue
		}
		if !privilegedSID((*windows.SID)(unsafe.Pointer(&ace.SidStart))) {
			return false
		}
	}
	return true
}

// makePublicReadable lets every user read path (the service's public IPC
// key), which the state folder's ACL otherwise does not.
func makePublicReadable(path string) error {
	sd, err := windows.SecurityDescriptorFromString("D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;BU)")
	if err != nil {
		return err
	}
	dacl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	return windows.SetNamedSecurityInfo(path, windows.SE_FILE_OBJECT,
		windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION, nil, nil, dacl, nil)
}
