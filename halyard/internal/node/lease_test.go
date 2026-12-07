//go:build linux

package node

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/control"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

// leaseCP stands in for the control plane's peer feed.
type leaseCP struct {
	mu       sync.Mutex
	key      ed25519.PrivateKey
	feed     control.PeerFeed
	down     bool
	seconds  int64
	issuedAt int64
	replay   *serverlist.SignedBlob // answer with this lease instead
	last     *serverlist.SignedBlob
	wrongSet bool
}

func (c *leaseCP) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.down {
		w.WriteHeader(503)
		return
	}
	hash := control.FeedHash(&c.feed)
	if c.wrongSet {
		hash = "not-this-set"
	}
	issued := c.issuedAt
	if issued == 0 {
		issued = time.Now().Unix()
	}
	l, _ := serverlist.SignLease(serverlist.PeerLease{Nonce: r.URL.Query().Get("nonce"), Revision: c.feed.Revision, PeersHash: hash, IssuedAt: issued, Seconds: c.seconds}, c.key)
	c.last = l
	out := control.LeaseResponse{Lease: *l}
	if c.replay != nil {
		out.Lease = *c.replay
	}
	if r.URL.Query().Get("since") != "" && r.URL.Query().Get("since") == jsonNum(c.feed.Revision) {
		// unchanged: lease only
	} else {
		f := c.feed
		out.Feed = &f
	}
	json.NewEncoder(w).Encode(out)
}

func jsonNum(n uint64) string { b, _ := json.Marshal(n); return string(b) }

func peerKey() string { k, _ := wgtypes.GeneratePrivateKey(); return k.PublicKey().String() }

type leaseEnv struct {
	cp  *leaseCP
	a   *Agent
	wg  *fakeWG
	now time.Time
	t   *testing.T
}

func newLeaseEnv(t *testing.T) *leaseEnv {
	pub, priv, _ := ed25519.GenerateKey(nil)
	cp := &leaseCP{key: priv, seconds: 600, feed: control.PeerFeed{Revision: 1, Peers: []control.PeerEntry{{PublicKey: peerKey(), IPv4: "10.64.0.2/32", IPv6: "fd68:616c::2/128"}}}}
	srv := httptest.NewServer(cp)
	t.Cleanup(srv.Close)
	e := &leaseEnv{cp: cp, wg: &fakeWG{}, now: time.Now(), t: t}
	e.a = &Agent{cfg: Config{ControlURL: srv.URL, MaxPeers: 500}, wg: e.wg, http: srv.Client(), leaseKeys: []ed25519.PublicKey{pub}}
	e.a.now = func() time.Time { return e.now }
	return e
}

func (e *leaseEnv) sync() error { return e.a.Sync(context.Background()) }

func (e *leaseEnv) peers() int { return len(e.wg.peers) }

func (e *leaseEnv) wait(d time.Duration) error {
	e.now = e.now.Add(d)
	return e.a.checkLease()
}

func TestLeaseRenewalAndExpiry(t *testing.T) {
	e := newLeaseEnv(t)
	if err := e.sync(); err != nil || e.peers() != 1 {
		t.Fatalf("first sync: %v, %d peers", err, e.peers())
	}
	// Renewal: unchanged set, lease only; the deadline moves forward.
	e.wait(500 * time.Second)
	first := e.a.leaseUntil
	if err := e.sync(); err != nil {
		t.Fatal(err)
	}
	if !e.a.leaseUntil.After(first) || e.peers() != 1 {
		t.Fatal("lease not renewed")
	}
	// Outage: peers kept while the lease lasts, then all removed.
	e.cp.mu.Lock()
	e.cp.down = true
	e.cp.mu.Unlock()
	e.sync()
	if e.wait(599 * time.Second); e.peers() != 1 {
		t.Fatal("peers removed before the lease ran out")
	}
	if err := e.wait(2 * time.Second); err == nil || e.peers() != 0 {
		t.Fatalf("expired lease: err %v, %d peers", err, e.peers())
	}
	// Reconnection: the control plane is back; the full set and a new
	// lease are fetched again.
	e.cp.mu.Lock()
	e.cp.down = false
	e.cp.mu.Unlock()
	if err := e.sync(); err != nil || e.peers() != 1 {
		t.Fatalf("after reconnection: %v, %d peers", err, e.peers())
	}
}

func TestLeaseRefusedWhenNotGenuine(t *testing.T) {
	_, other, _ := ed25519.GenerateKey(nil)
	for name, spoil := range map[string]func(e *leaseEnv){
		"invalid signature": func(e *leaseEnv) { e.cp.key = other },
		"replayed lease": func(e *leaseEnv) {
			e.cp.replay = e.cp.last // issued for the previous request
		},
		"lease for another peer set": func(e *leaseEnv) { e.cp.wrongSet = true },
		"lease longer than the cap":  func(e *leaseEnv) { e.cp.seconds = serverlist.MaxLeaseSeconds + 1 },
	} {
		e := newLeaseEnv(t)
		if err := e.sync(); err != nil {
			t.Fatal(err)
		}
		e.wait(300 * time.Second)
		until := e.a.leaseUntil
		e.cp.mu.Lock()
		spoil(e)
		e.cp.feed.Revision = 2
		e.cp.feed.Peers = append(e.cp.feed.Peers, control.PeerEntry{PublicKey: peerKey(), IPv4: "10.64.0.3/32", IPv6: "fd68:616c::3/128"})
		e.cp.mu.Unlock()
		if err := e.sync(); err == nil {
			t.Errorf("%s: accepted", name)
		}
		if e.peers() != 1 || !e.a.leaseUntil.Equal(until) {
			t.Errorf("%s: peer set or lease changed (%d peers)", name, e.peers())
		}
		// The old lease still runs out on time.
		if e.wait(301 * time.Second); e.peers() != 0 {
			t.Errorf("%s: peers kept past the lease", name)
		}
	}
}

// A revoked device leaves the peer set at the next sync.
func TestLeaseRevokedDeviceRemoved(t *testing.T) {
	e := newLeaseEnv(t)
	keep := control.PeerEntry{PublicKey: peerKey(), IPv4: "10.64.0.9/32", IPv6: "fd68:616c::9/128"}
	e.cp.feed.Peers = append(e.cp.feed.Peers, keep)
	e.sync()
	e.cp.mu.Lock()
	e.cp.feed.Revision = 2
	e.cp.feed.Peers = []control.PeerEntry{keep}
	e.cp.mu.Unlock()
	if err := e.sync(); err != nil {
		t.Fatal(err)
	}
	if e.peers() != 1 || e.wg.peers[0].PublicKey.String() != keep.PublicKey {
		t.Fatalf("revoked device still served: %+v", e.wg.peers)
	}
}

// The lease is counted on the node's monotonic clock from when it sent
// the request: the control plane's IssuedAt (a skewed or rolled-back
// clock on either side) does not change how long it lasts.
func TestLeaseIgnoresWallClocks(t *testing.T) {
	for _, skew := range []time.Duration{-365 * 24 * time.Hour, 365 * 24 * time.Hour} {
		e := newLeaseEnv(t)
		e.a.now = nil // the real clock
		e.cp.issuedAt = time.Now().Add(skew).Unix()
		before := time.Now()
		if err := e.sync(); err != nil {
			t.Fatalf("skew %v: %v", skew, err)
		}
		if d := e.a.leaseUntil.Sub(before); d < 599*time.Second || d > 601*time.Second {
			t.Fatalf("skew %v: lease lasts %v", skew, d)
		}
		// time.Now carries a monotonic reading, which After/Sub use:
		// setting the system clock back does not extend the lease.
		if !strings.Contains(e.a.leaseUntil.String(), "m=") {
			t.Fatal("lease deadline has no monotonic clock reading")
		}
	}
}

// After a restart the node serves no one until it holds a new lease.
func TestNodeRestartDropsUnleasedPeers(t *testing.T) {
	e := newLeaseEnv(t)
	k, _ := wgtypes.GeneratePrivateKey()
	e.wg.peers = []wgtypes.Peer{{PublicKey: k.PublicKey()}} // left over in the kernel
	e.cp.mu.Lock()
	e.cp.down = true
	e.cp.mu.Unlock()
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	e.a.Run(ctx)
	if e.peers() != 0 {
		t.Fatal("peers from before the restart kept without a lease")
	}
}

func TestNewRequiresLeaseKeys(t *testing.T) {
	dir := t.TempDir()
	tok := dir + "/token"
	writeFile(t, tok, "x")
	if _, err := New(Config{NodeTokenFile: tok, PrivateKeyFile: dir + "/key"}); err == nil || !strings.Contains(err.Error(), "leaseKeys") {
		t.Fatalf("missing lease keys: %v", err)
	}
	if _, err := New(Config{NodeTokenFile: tok, PrivateKeyFile: dir + "/key", LeaseKeys: []string{"bad"}}); err == nil {
		t.Fatal("malformed lease key accepted")
	}
}

func writeFile(t *testing.T, p, s string) {
	t.Helper()
	if err := os.WriteFile(p, []byte(s), 0o600); err != nil {
		t.Fatal(err)
	}
}
