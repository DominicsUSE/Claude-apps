package daemon

import (
	"context"
	"net/netip"
	"path/filepath"
	"sync"
	"testing"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/keystore"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
)

// recBackend records calls in order.
type recBackend struct {
	mu    sync.Mutex
	calls []string
}

func (b *recBackend) rec(s string) { b.mu.Lock(); b.calls = append(b.calls, s); b.mu.Unlock() }
func (b *recBackend) Up(*wgconf.Config, netip.AddrPort, tunnel.Options) error {
	b.rec("up")
	return nil
}
func (b *recBackend) Down() error                     { b.rec("down"); return nil }
func (b *recBackend) Stats() (tunnel.Stats, error)    { return tunnel.Stats{}, nil }
func (b *recBackend) Block(tunnel.BlockRules) error   { b.rec("block"); return nil }
func (b *recBackend) Unblock() error                  { b.rec("unblock"); return nil }
func (b *recBackend) Protections() tunnel.Protections { return tunnel.Protections{} }

func withRecover(t *testing.T, b *recBackend) {
	old := recoverAfterCrash
	recoverAfterCrash = func(string) { b.rec("recover") }
	t.Cleanup(func() { recoverAfterCrash = old })
}

// After a crash while connected, the block must be in place before the
// crashed run's protection table is removed: otherwise there is a moment
// with no rules at all.
func TestStartBlocksBeforeClearingCrashState(t *testing.T) {
	b := &recBackend{}
	withRecover(t, b)
	d := newRecDaemon(t, b)
	d.settings.KillSwitch = "always" // "on" after a crash while connected takes the same path
	ctx, cancel := context.WithCancel(context.Background())
	cancel() // background loops exit at once
	d.Start(ctx)
	b.mu.Lock()
	calls := append([]string(nil), b.calls...)
	b.mu.Unlock()
	if len(calls) < 3 || calls[0] != "block" || calls[1] != "recover" || calls[2] != "block" {
		t.Fatalf("calls %v, want block, recover, block", calls)
	}
}

func newRecDaemon(t *testing.T, b *recBackend) *Daemon {
	dir := t.TempDir()
	ks, err := keystore.Open(filepath.Join(dir, "secrets"))
	if err != nil {
		t.Fatal(err)
	}
	d := &Daemon{opts: Options{StateDir: dir}, backend: b, keys: ks, settings: defaultSettings()}
	d.settings.AutoConnect = false
	return d
}

func TestShutdownKeepsBlockWithAlways(t *testing.T) {
	for ks, wantUnblock := range map[string]bool{"always": false, "on": true, "off": true} {
		b := &recBackend{}
		d := newRecDaemon(t, b)
		d.settings.KillSwitch = ks
		d.Shutdown()
		unblocked := false
		for _, c := range b.calls {
			unblocked = unblocked || c == "unblock"
		}
		if unblocked != wantUnblock {
			t.Errorf("%s: calls %v", ks, b.calls)
		}
	}
}
