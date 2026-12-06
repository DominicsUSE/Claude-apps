//go:build windows

package ipc

import (
	"context"
	"net"

	"github.com/Microsoft/go-winio"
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
