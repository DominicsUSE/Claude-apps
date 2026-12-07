//go:build windows

package ipc

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
)

var Path = `\\.\pipe\halyard`

// KeyPath is where the service publishes its IPC identity public key.
var KeyPath = filepath.Join(os.Getenv("ProgramData"), "Halyard", "ipc.pub")

// trustedKey reports whether path and its folder are owned by SYSTEM or
// Administrators and are not links: a standard user cannot have written it.
func trustedKey(path string) bool {
	for _, p := range []string{path, filepath.Dir(path)} {
		st, err := os.Lstat(p)
		if err != nil || st.Mode()&os.ModeSymlink != 0 || st.Mode()&os.ModeIrregular != 0 {
			return false
		}
		sd, err := windows.GetNamedSecurityInfo(p, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION)
		if err != nil {
			return false
		}
		owner, _, err := sd.Owner()
		if err != nil || !(owner.IsWellKnown(windows.WinLocalSystemSid) || owner.IsWellKnown(windows.WinBuiltinAdministratorsSid)) {
			return false
		}
	}
	return true
}

// SYSTEM and Administrators: full control. Interactively logged-on users:
// read/write (they can control the VPN, as with every desktop VPN client).
// Network logons and services running as other accounts get nothing.
//
// Users get 0x12019b = FILE_GENERIC_READ | FILE_GENERIC_WRITE without
// FILE_CREATE_PIPE_INSTANCE (0x4). GENERIC_WRITE would include that right
// and let any logged-on user add their own instance of the service's pipe
// and answer some of the clients in its place.
const pipeSDDL = "D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;0x12019b;;;IU)"

func Listen() (net.Listener, error) {
	return winio.ListenPipe(Path, &winio.PipeConfig{SecurityDescriptor: pipeSDDL, InputBufferSize: 65536, OutputBufferSize: 65536})
}

// Dial connects to the service and checks that the pipe belongs to it.
// While the service is stopped, any local user could create a pipe with
// the same name and answer in its place (fake status, read the account
// number). The server's process must be SYSTEM or an elevated
// administrator, which such a user cannot be.
func Dial(ctx context.Context) (net.Conn, error) {
	// Ask only for what the pipe ACL grants users: read, and write data
	// without the right to create pipe instances.
	c, err := winio.DialPipeAccess(ctx, Path, windows.GENERIC_READ|windows.FILE_WRITE_DATA)
	if err != nil {
		return nil, err
	}
	f, ok := c.(interface{ Fd() uintptr })
	var pid uint32
	if !ok || windows.GetNamedPipeServerProcessId(windows.Handle(f.Fd()), &pid) != nil || !privileged(pid) {
		c.Close()
		return nil, errors.New("the Halyard pipe is not served by the Halyard service (another program created it); restart the service")
	}
	return c, nil
}

// PeerAdmin reports whether the client process at the other end of the pipe
// runs with an elevated administrator token (or as SYSTEM). It looks up the
// client's process through the pipe handle; nothing the client sends counts.
func PeerAdmin(c net.Conn) bool {
	f, ok := c.(interface{ Fd() uintptr })
	if !ok {
		return false
	}
	var pid uint32
	if err := windows.GetNamedPipeClientProcessId(windows.Handle(f.Fd()), &pid); err != nil {
		return false
	}
	return privileged(pid)
}

// privileged reports whether process pid runs as SYSTEM or with an
// elevated administrator token.
func privileged(pid uint32) bool {
	p, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return false
	}
	defer windows.CloseHandle(p)
	var tok windows.Token
	if err := windows.OpenProcessToken(p, windows.TOKEN_QUERY, &tok); err != nil {
		return false
	}
	defer tok.Close()
	if tok.IsElevated() {
		return true
	}
	u, err := tok.GetTokenUser()
	return err == nil && u.User.Sid.IsWellKnown(windows.WinLocalSystemSid)
}
