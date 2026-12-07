package daemon

import (
	"context"
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"crypto/ed25519"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
)

type rulesBackend struct {
	recBackend
	rmu   sync.Mutex
	rules []tunnel.BlockRules
}

func (b *rulesBackend) Block(r tunnel.BlockRules) error {
	b.rmu.Lock()
	b.rules = append(b.rules, r)
	b.rmu.Unlock()
	return nil
}

func (b *rulesBackend) allowed() []netip.AddrPort {
	b.rmu.Lock()
	defer b.rmu.Unlock()
	if len(b.rules) == 0 {
		return nil
	}
	r := b.rules[len(b.rules)-1]
	return append(append([]netip.AddrPort(nil), r.Allow...), r.Control...)
}

// A computer with the kill switch set to "always" that was off for longer
// than a server list lives boots into the block. DNS is blocked before the
// control plane's name can be resolved, and the cached list has expired.
// It must still be able to reach the control plane (and the servers of the
// expired list) to fetch a new list, or it is locked out for good.
func TestRebootWithBlockedDNSAndExpiredListNotLockedOut(t *testing.T) {
	needsStore(t)
	f := newFixture(t)
	dir := t.TempDir()
	ctl := netip.MustParseAddrPort("192.0.2.10:8443")
	lookups := 0
	old := lookupNetIP
	t.Cleanup(func() { lookupNetIP = old })
	lookupNetIP = func(context.Context, string, string) ([]netip.Addr, error) {
		lookups++
		return []netip.Addr{ctl.Addr()}, nil
	}
	opts := Options{StateDir: dir, ControlURL: "https://control.example:8443", PinnedKeys: []ed25519.PublicKey{f.listPub}, RootKeys: []ed25519.PublicKey{f.rootPub}}

	// First run: the name resolves, the list is fresh.
	b1 := &rulesBackend{}
	opts.Backend = b1
	d1, err := New(opts)
	if err != nil {
		t.Fatal(err)
	}
	if err := d1.block(); err != nil {
		t.Fatal(err)
	}
	if !slices.Contains(b1.allowed(), ctl) || lookups != 1 {
		t.Fatalf("first run allows %v", b1.allowed())
	}
	// A genuine list that has since expired is what the cache holds.
	listAt := time.Now().Add(-30 * 24 * time.Hour)
	if err := os.WriteFile(filepath.Join(dir, "servers.json"), f.list(t, 5, listAt, f.good), 0o600); err != nil {
		t.Fatal(err)
	}

	// Reboot: every lookup fails (DNS is blocked), "always" is on.
	lookupNetIP = func(context.Context, string, string) ([]netip.Addr, error) {
		return nil, errors.New("blocked")
	}
	b2 := &rulesBackend{}
	opts.Backend = b2
	d2, err := New(opts)
	if err != nil {
		t.Fatal(err)
	}
	if d2.list != nil {
		t.Fatal("an expired list was accepted for connecting")
	}
	d2.settings.KillSwitch = "always"
	d2.settings.AutoConnect = false
	withRecover(t, &b2.recBackend)
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	d2.Start(ctx)
	b2.rmu.Lock()
	n := len(b2.rules)
	first := append(append([]netip.AddrPort(nil), b2.rules[0].Allow...), b2.rules[0].Control...)
	b2.rmu.Unlock()
	if n < 2 {
		t.Fatalf("%d blocks", n)
	}
	srv := netip.AddrPortFrom(netip.MustParseAddr(f.good.IPv4), uint16(f.good.Port))
	for i, allow := range [][]netip.AddrPort{first, b2.allowed()} {
		if !slices.Contains(allow, ctl) {
			t.Errorf("block %d after reboot does not allow the control plane (%v): locked out", i, allow)
		}
		if !slices.Contains(allow, srv) {
			t.Errorf("block %d after reboot does not allow the expired list's server (%v)", i, allow)
		}
	}
	// Servers are opened for UDP only, the control plane for TCP only.
	b2.rmu.Lock()
	last := b2.rules[len(b2.rules)-1]
	b2.rmu.Unlock()
	if slices.Contains(last.Allow, ctl) || !slices.Contains(last.Control, ctl) || slices.Contains(last.Control, srv) {
		t.Errorf("server and control plane holes mixed up: udp %v tcp %v", last.Allow, last.Control)
	}
	// Connecting still needs a valid list.
	if v := d2.Servers(); len(v) != 0 {
		t.Errorf("servers of an expired list offered for connecting: %v", v)
	}
}

// A list dated far in the future would freeze the client on it (lists
// older than the newest seen are refused). It is refused instead.
func TestFutureDatedListRefused(t *testing.T) {
	f := newFixture(t)
	d := f.daemon(t, t.TempDir())
	if err := d.acceptList(f.list(t, 1, time.Now().Add(72*time.Hour), f.good)); err == nil {
		t.Fatal("future-dated list accepted")
	}
	if err := d.acceptList(f.list(t, 2, time.Now(), f.good)); err != nil {
		t.Fatalf("current list refused after the future one: %v", err)
	}
}

// A damaged rollback-protection store is not silently reset: it is rebuilt
// from the last saved signed list (so an older list is still refused) and
// the status says what happened.
func TestDamagedTrustStoreRebuiltNotReset(t *testing.T) {
	needsStore(t)
	f := newFixture(t)
	dir := t.TempDir()
	opts := Options{StateDir: dir, PinnedKeys: []ed25519.PublicKey{f.listPub}, RootKeys: []ed25519.PublicKey{f.rootPub}, Backend: &recBackend{}}
	now := time.Now()
	oldList := f.list(t, 3, now.Add(-2*time.Hour), f.good)
	newList := f.list(t, 9, now.Add(-time.Hour), f.good)
	d, err := New(opts)
	if err != nil {
		t.Fatal(err)
	}
	if err := d.acceptList(newList); err != nil {
		t.Fatal(err)
	}
	os.WriteFile(filepath.Join(dir, "servers.json"), newList, 0o600)
	if err := d.keys.Put("trust", []byte("{damaged")); err != nil {
		t.Fatal(err)
	}

	d2, err := New(opts)
	if err != nil {
		t.Fatal(err)
	}
	if err := d2.acceptList(oldList); err == nil {
		t.Fatal("after the damage an older list was accepted: protection was reset")
	}
	if w := d2.Status().Warnings; len(w) != 1 || !strings.Contains(w[0], "rebuilt") {
		t.Fatalf("warnings %q", w)
	}

	// Nothing to rebuild from: the status says protection is weakened.
	os.Remove(filepath.Join(dir, "servers.json"))
	d2.keys.Put("trust", []byte("{damaged"))
	d3, err := New(opts)
	if err != nil {
		t.Fatal(err)
	}
	if w := d3.Status().Warnings; len(w) != 1 || !strings.Contains(w[0], "could be replayed") {
		t.Fatalf("warnings %q", w)
	}
}
