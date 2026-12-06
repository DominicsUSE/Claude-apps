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
)

type fileConfig struct {
	ControlURL string   `json:"controlURL"`
	PinnedKeys []string `json:"pinnedKeys"`
	CAFile     string   `json:"caFile"`
}

func run(ctx context.Context, stateDir, control, pinned, ca string) error {
	if err := secureStateDir(stateDir); err != nil {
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
	var keys []ed25519.PublicKey
	for _, k := range keysList {
		pk, err := serverlist.ParsePublicKey(strings.TrimSpace(k))
		if err != nil {
			return err
		}
		keys = append(keys, pk)
	}
	if ca == "" {
		ca = fc.CAFile
	}
	if control != "" && !strings.HasPrefix(control, "https://") && ca == "" {
		return fmt.Errorf("control plane URL must use https")
	}
	be, err := tunnel.New(stateDir)
	if err != nil {
		return err
	}
	d, err := daemon.New(daemon.Options{StateDir: stateDir, ControlURL: strings.TrimRight(control, "/"), PinnedKeys: keys, CAFile: ca, Backend: be, Version: version})
	if err != nil {
		return err
	}
	d.Start(ctx)
	l, err := ipc.Listen()
	if err != nil {
		return fmt.Errorf("ipc: %w", err)
	}
	srv := &http.Server{Handler: d.Handler(), ReadHeaderTimeout: 10 * time.Second}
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
	ca := flag.String("ca", "", "extra CA certificate for the control plane (test networks only)")
	sock := flag.String("socket", "", "IPC socket path (default "+ipc.Path+")")
	flag.Parse()
	if *sock != "" {
		ipc.Path = *sock
	}
	ctx, cancel := signalContext()
	defer cancel()
	if err := run(ctx, *stateDir, *control, *pinned, *ca); err != nil {
		log.Fatal(err)
	}
}
