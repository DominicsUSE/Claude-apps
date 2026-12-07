//go:build windows

package ipc

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"unsafe"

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

// ServiceName is the Windows service that serves the pipe.
const ServiceName = "HalyardDaemon"

// Dial connects to the service and checks that the pipe belongs to it.
// While the service is stopped, any local user could create a pipe with
// the same name and answer in its place (fake status, read the account
// number). The server's process must be the one the Service Control
// Manager reports for the Halyard service (only an administrator can
// install a service under that name), or run as SYSTEM or elevated.
//
// The service-PID check is what works for a standard user: opening the
// token of a SYSTEM process needs rights a non-elevated user normally lacks,
// so privileged() alone would refuse the genuine service for them. Querying
// a service's status is granted to interactive users by Windows' default
// service security.
func Dial(ctx context.Context) (net.Conn, error) {
	// Ask only for what the pipe ACL grants users: read, and write data
	// without the right to create pipe instances.
	c, err := winio.DialPipeAccess(ctx, Path, windows.GENERIC_READ|windows.FILE_WRITE_DATA)
	if err != nil {
		return nil, err
	}
	f, ok := c.(interface{ Fd() uintptr })
	var pid uint32
	if !ok || windows.GetNamedPipeServerProcessId(windows.Handle(f.Fd()), &pid) != nil || !(pid == servicePID(ServiceName) || privileged(pid)) {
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

// servicePID returns the process id the Service Control Manager reports
// for a running service, or 0 (never a valid pipe server) if the service is
// not running or cannot be queried.
func servicePID(name string) uint32 {
	m, err := windows.OpenSCManager(nil, nil, windows.SC_MANAGER_CONNECT)
	if err != nil {
		return 0
	}
	defer windows.CloseServiceHandle(m)
	n, err := windows.UTF16PtrFromString(name)
	if err != nil {
		return 0
	}
	s, err := windows.OpenService(m, n, windows.SERVICE_QUERY_STATUS)
	if err != nil {
		return 0
	}
	defer windows.CloseServiceHandle(s)
	var st windows.SERVICE_STATUS_PROCESS
	var need uint32
	if windows.QueryServiceStatusEx(s, windows.SC_STATUS_PROCESS_INFO, (*byte)(unsafe.Pointer(&st)), uint32(unsafe.Sizeof(st)), &need) != nil {
		return 0
	}
	if st.CurrentState != windows.SERVICE_RUNNING && st.CurrentState != windows.SERVICE_START_PENDING && st.CurrentState != windows.SERVICE_STOP_PENDING {
		return 0
	}
	return st.ProcessId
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
