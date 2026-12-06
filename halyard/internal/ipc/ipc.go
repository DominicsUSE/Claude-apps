// Package ipc is the local control channel between the unprivileged UI/CLI
// and the privileged daemon: a Unix socket on Linux/macOS, a named pipe on
// Windows. Access is limited by OS permissions on the socket/pipe. Browsers
// cannot reach either, so a web page cannot drive the daemon.
package ipc

import (
	"context"
	"net"
	"net/http"
	"time"
)

// Client returns an HTTP client whose every request goes over the IPC channel.
func Client() *http.Client {
	return &http.Client{Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) { return Dial(ctx) },
	}, Timeout: 120 * time.Second}
}
