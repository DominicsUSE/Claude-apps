//go:build windows

package ipc

import (
	"context"
	"net"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
)

var Path = `\\.\pipe\halyard`

// SYSTEM and Administrators: full control. Interactively logged-on users:
// read/write (they can control the VPN, as with every desktop VPN client).
// Network logons and services running as other accounts get nothing.
const pipeSDDL = "D:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGW;;;IU)"

func Listen() (net.Listener, error) {
	return winio.ListenPipe(Path, &winio.PipeConfig{SecurityDescriptor: pipeSDDL, InputBufferSize: 65536, OutputBufferSize: 65536})
}

func Dial(ctx context.Context) (net.Conn, error) {
	return winio.DialPipeContext(ctx, Path)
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
