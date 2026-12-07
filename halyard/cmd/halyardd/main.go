// halyardd is the privileged Halyard VPN daemon (a Windows service, or a
// systemd service on Linux).
package main

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/daemon"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
)

// Set at build time for a given network (see build scripts); overridable by
// halyard.json in the state directory. These are public values: the control
// plane URL and the public half of its list-signing key.
var (
	version           = "dev"
	defaultControlURL = ""
	defaultPinnedKeys = ""
	defaultRootKeys   = ""
)

type fileConfig struct {
	ControlURL string   `json:"controlURL"`
	PinnedKeys []string `json:"pinnedKeys"`
	CAFile     string   `json:"caFile"`
	// RootKeys: offline keys that certify servers. When set, a server
	// without a valid certificate is ignored even in a correctly signed list.
	RootKeys []string `json:"rootKeys"`
}

func parseKeys(list []string) ([]ed25519.PublicKey, error) {
	var keys []ed25519.PublicKey
	for _, k := range list {
		if strings.TrimSpace(k) == "" {
			continue
		}
		pk, err := serverlist.ParsePublicKey(strings.TrimSpace(k))
		if err != nil {
			return nil, err
		}
		keys = append(keys, pk)
	}
	return keys, nil
}

func run(ctx context.Context, stateDir, control, pinned, roots, ca string) error {
	if err := secureStateDir(stateDir); err != nil {
		return fmt.Errorf("state folder: %w", err)
	}
	if err := removeUntrusted(stateDir, log.Printf); err != nil {
		return fmt.Errorf("state folder: %w", err)
	}
	var fc fileConfig
	cfgPath := filepath.Join(stateDir, "halyard.json")
	if b, err := os.ReadFile(cfgPath); err == nil {
		// It chooses the control plane and the keys the server list must be
		// signed with, so only a file an administrator wrote is honoured.
		if !trustedFile(cfgPath) {
			log.Printf("ignoring %s: not owned by an administrator", cfgPath)
		} else if err := json.Unmarshal(b, &fc); err != nil {
			return fmt.Errorf("halyard.json: %w", err)
		}
	}
	if control == "" {
		control = fc.ControlURL
	}
	if control == "" {
		control = defaultControlURL
	}
	keysList := fc.PinnedKeys
	if pinned != "" {
		keysList = strings.Split(pinned, ",")
	} else if len(keysList) == 0 && defaultPinnedKeys != "" {
		keysList = strings.Split(defaultPinnedKeys, ",")
	}
	keys, err := parseKeys(keysList)
	if err != nil {
		return err
	}
	rootList := fc.RootKeys
	if roots != "" {
		rootList = strings.Split(roots, ",")
	} else if len(rootList) == 0 && defaultRootKeys != "" {
		rootList = strings.Split(defaultRootKeys, ",")
	}
	rootKeys, err := parseKeys(rootList)
	if err != nil {
		return fmt.Errorf("root keys: %w", err)
	}
	if ca == "" && fc.CAFile != "" {
		// An extra CA lets whoever controls the file impersonate the
		// control plane: honour it only if an administrator wrote it.
		if !trustedFile(fc.CAFile) {
			return fmt.Errorf("caFile %s is not owned by an administrator", fc.CAFile)
		}
		ca = fc.CAFile
	}
	if err := checkControlURL(control); err != nil {
		return err
	}
	be, err := tunnel.New(stateDir)
	if err != nil {
		return err
	}
	d, err := daemon.New(daemon.Options{StateDir: stateDir, ControlURL: strings.TrimRight(control, "/"), PinnedKeys: keys, RootKeys: rootKeys, CAFile: ca, Backend: be, Version: version})
	if err != nil {
		return err
	}
	d.Start(ctx)
	idKey, err := d.IPCIdentity()
	if err != nil {
		return fmt.Errorf("ipc identity: %w", err)
	}
	// Rewritten at every start: replaces any file planted before the state
	// folder was locked down.
	if err := ipc.WritePublicKey(filepath.Join(stateDir, "ipc.pub"), idKey.Public().(ed25519.PublicKey)); err != nil {
		return fmt.Errorf("ipc identity: %w", err)
	}
	l, err := listenIPC(ctx)
	if err != nil {
		d.Shutdown()
		return fmt.Errorf("ipc: %w", err)
	}
	srv := &http.Server{Handler: ipc.Sign(d.Handler(), idKey, map[string]bool{"/v1/events": true}), ReadHeaderTimeout: 10 * time.Second,
		ConnContext: func(ctx context.Context, c net.Conn) context.Context { return daemon.WithPeer(ctx, ipc.PeerAdmin(c)) }}
	go func() {
		<-ctx.Done()
		srv.Close()
	}()
	log.Printf("halyardd %s listening on %s", version, ipc.Path)
	if err := srv.Serve(l); err != nil && err != http.ErrServerClosed {
		return err
	}
	// Service stop (shutdown/uninstall): the tunnel goes down with the
	// daemon. With the kill switch on "always", a Windows reboot reapplies
	// the block when the service starts again.
	d.Shutdown()
	return nil
}

// listenIPC keeps trying while another process holds the IPC name (on
// Windows any interactive user can create the pipe while the service is
// down). Exiting instead would drop the service's kill switch with it and,
// after the service manager's retries, leave traffic unprotected or the
// machine offline (red team C2-4). The block stays up while this waits.
func listenIPC(ctx context.Context) (net.Listener, error) {
	delay := time.Second
	for {
		l, err := ipc.Listen()
		if err == nil {
			return l, nil
		}
		log.Printf("cannot open %s (%v); another process may hold the name, retrying in %s", ipc.Path, err, delay)
		select {
		case <-ctx.Done():
			return nil, err
		case <-time.After(delay):
		}
		delay = min(delay*2, time.Minute)
	}
}

func main() {
	if handled, err := platformMain(); handled {
		if err != nil {
			log.Fatal(err)
		}
		return
	}
	stateDir := flag.String("state", defaultStateDir(), "state directory")
	control := flag.String("control", "", "control plane URL (https://...)")
	pinned := flag.String("pinned", "", "comma-separated base64 Ed25519 server-list signing keys")
	roots := flag.String("roots", "", "comma-separated base64 Ed25519 root keys that certify servers (optional)")
	ca := flag.String("ca", "", "extra CA certificate for the control plane (test networks only)")
	sock := flag.String("socket", "", "IPC socket path (default "+ipc.Path+")")
	flag.Parse()
	if *sock != "" {
		ipc.Path = *sock
	}
	ctx, cancel := signalContext()
	defer cancel()
	if err := run(ctx, *stateDir, *control, *pinned, *roots, *ca); err != nil {
		log.Fatal(err)
	}
}

// checkControlURL refuses a control plane that is not reached over TLS. A
// custom CA does not relax this: it changes whom TLS trusts, not whether
// TLS is used.
func checkControlURL(u string) error {
	if u != "" && !strings.HasPrefix(u, "https://") {
		return fmt.Errorf("control plane URL must use https")
	}
	return nil
}
