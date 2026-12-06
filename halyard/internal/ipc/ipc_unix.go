//go:build !windows

package ipc

import (
	"context"
	"net"
	"os"
	"os/user"
	"path/filepath"
	"strconv"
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
