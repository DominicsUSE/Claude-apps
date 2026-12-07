// Package ipc is the local control channel between the unprivileged UI/CLI
// and the privileged daemon: a Unix socket on Linux/macOS, a named pipe on
// Windows. Access is limited by OS permissions on the socket/pipe. Browsers
// cannot reach either, so a web page cannot drive the daemon.
package ipc

import (
	"context"
	"crypto/ed25519"
	"net"
	"net/http"
	"time"
)

// Client returns an HTTP client whose every request goes over the IPC
// channel and whose every response must carry the service's signature
// (see auth.go). The key is read from KeyPath, which must be writable only
// by administrators (root).
func Client() *http.Client {
	base := &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) { return Dial(ctx) },
	}
	return &http.Client{Transport: verifyingTransport{base: base, key: func() (ed25519.PublicKey, error) {
		return ReadPublicKey(KeyPath, trustedKey)
	}}, Timeout: 120 * time.Second}
}

// KeyTrusted reports whether the published IPC public key file could only
// have been written by root/SYSTEM/Administrators. Programs that read the
// key themselves (the desktop app, through `halyard ipc-stdio`) rely on the
// helper having checked this.
func KeyTrusted() bool { return trustedKey(KeyPath) }
