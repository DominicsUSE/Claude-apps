//go:build !windows

package ipc

import (
	"context"
	"net"
	"os"
	"os/user"
	"path/filepath"
	"strconv"

	"golang.org/x/sys/unix"
)

var Path = "/run/halyard/halyard.sock"

// Listen creates the socket readable by root and the "halyard" group (the
// installer adds desktop users to it); 0600 if that group does not exist.
func Listen() (net.Listener, error) {
	os.MkdirAll(filepath.Dir(Path), 0o755)
	os.Remove(Path)
	l, err := net.Listen("unix", Path)
	if err != nil {
		return nil, err
	}
	mode := os.FileMode(0o600)
	if g, err := user.LookupGroup("halyard"); err == nil {
		if gid, err := strconv.Atoi(g.Gid); err == nil && os.Chown(Path, 0, gid) == nil {
			mode = 0o660
		}
	}
	os.Chmod(Path, mode)
	return l, nil
}

func Dial(ctx context.Context) (net.Conn, error) {
	var d net.Dialer
	return d.DialContext(ctx, "unix", Path)
}

// PeerAdmin reports whether the process at the other end of c runs as root,
// from the kernel's record of the connecting process (SO_PEERCRED), not
// from anything the client says.
func PeerAdmin(c net.Conn) bool {
	uc, ok := c.(*net.UnixConn)
	if !ok {
		return false
	}
	raw, err := uc.SyscallConn()
	if err != nil {
		return false
	}
	admin := false
	raw.Control(func(fd uintptr) {
		cred, err := unix.GetsockoptUcred(int(fd), unix.SOL_SOCKET, unix.SO_PEERCRED) // #nosec G115 -- a file descriptor
		admin = err == nil && cred.Uid == 0
	})
	return admin
}
