package daemon

import (
	"context"
	"crypto/ed25519"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/keystore"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

type fixture struct {
	listPub, rootPub   ed25519.PublicKey
	listPriv, rootPriv ed25519.PrivateKey
	crl                serverlist.SignedBlob
	good, rogue        serverlist.Server
	now                time.Time
}

func newFixture(t *testing.T) *fixture {
	f := &fixture{now: time.Now()}
	f.listPub, f.listPriv, _ = ed25519.GenerateKey(nil)
	f.rootPub, f.rootPriv, _ = ed25519.GenerateKey(nil)
	f.good = serverlist.Server{ID: "lt-vno-001", Country: "LT", CountryName: "Lithuania", PhysicalCountry: "LT", City: "Vilnius",
		Ownership: "home", Provider: "Home", PublicKey: "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=", IPv4: "203.0.113.1", Port: 51820}
	c, err := serverlist.SignCert(serverlist.NodeCert{Serial: 1, ID: f.good.ID, PublicKey: f.good.PublicKey, Country: "LT",
		CountryName: "Lithuania", City: "Vilnius", PhysicalCountry: "LT", Provider: "Home", Ownership: "home",
		LocationBasis: "operator", IssuedAt: f.now.Unix(), Expires: f.now.Add(24 * time.Hour).Unix()}, f.rootPriv)
	if err != nil {
		t.Fatal(err)
	}
	f.good.Cert = c
	r, err := serverlist.SignRevocations(serverlist.Revocations{Number: 1, IssuedAt: f.now.Unix(), Expires: f.now.Add(24 * time.Hour).Unix()}, f.rootPriv)
	if err != nil {
		t.Fatal(err)
	}
	f.crl = *r
	f.rogue = serverlist.Server{ID: "us-nyc-001", Country: "US", PhysicalCountry: "US", City: "New York", Ownership: "rented",
		PublicKey: "HIgo9xNzJMWLKASShiTqIybxZ0U3wGLiUeJ1PKf8ykw=", IPv4: "198.51.100.7", Port: 51820}
	return f
}

func (f *fixture) list(t *testing.T, serial uint64, at time.Time, servers ...serverlist.Server) []byte {
	env, err := serverlist.Sign(&serverlist.List{Serial: serial, GeneratedAt: at, Expires: at.Add(6 * time.Hour),
		Servers: servers, Revocations: []serverlist.SignedBlob{f.crl}}, f.listPriv)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(env)
	return b
}

func (f *fixture) daemon(t *testing.T, dir string) *Daemon {
	ks, err := keystore.Open(filepath.Join(dir, "secrets"))
	if err != nil {
		t.Fatal(err)
	}
	d := &Daemon{opts: Options{StateDir: dir, PinnedKeys: []ed25519.PublicKey{f.listPub}, RootKeys: []ed25519.PublicKey{f.rootPub}}, keys: ks}
	if b, err := ks.Get("trust"); err == nil {
		json.Unmarshal(b, &d.trust)
	}
	return d
}

// needsStore skips a test that restarts the daemon when this process
// cannot read back its own key store: on Windows the store is SYSTEM-only
// and CI runs as an elevated administrator (the service itself is SYSTEM).
func needsStore(t *testing.T) {
	ks, err := keystore.Open(filepath.Join(t.TempDir(), "probe"))
	if err == nil {
		err = ks.Put("probe", []byte("x"))
	}
	if err == nil {
		_, err = ks.Get("probe")
	}
	if err != nil {
		t.Skipf("key store not readable outside the service account: %v", err)
	}
}

// A compromised control plane can sign lists, but cannot certify servers:
// with root keys pinned, an uncertified server is ignored.
func TestAcceptListCertificates(t *testing.T) {
	f := newFixture(t)
	d := f.daemon(t, t.TempDir())
	if err := d.acceptList(f.list(t, 1, f.now, f.good, f.rogue)); err != nil {
		t.Fatal(err)
	}
	if len(d.list.Servers) != 1 || d.list.Servers[0].ID != "lt-vno-001" || d.list.Servers[0].Trust == nil {
		t.Fatalf("servers: %+v", d.list.Servers)
	}
}

// Rollback scenarios. Each replays an old, correctly signed, unexpired list.
func TestListRollbackScenarios(t *testing.T) {
	f := newFixture(t)
	old := f.list(t, 1, f.now.Add(-time.Hour), f.good, f.rogue)
	newer := f.list(t, 2, f.now, f.good)

	t.Run("replayed older list", func(t *testing.T) {
		d := f.daemon(t, t.TempDir())
		if err := d.acceptList(newer); err != nil {
			t.Fatal(err)
		}
		if err := d.acceptList(old); err == nil {
			t.Fatal("older list accepted")
		}
	})
	t.Run("lower serial with a newer timestamp", func(t *testing.T) {
		d := f.daemon(t, t.TempDir())
		d.acceptList(newer)
		if err := d.acceptList(f.list(t, 1, f.now.Add(time.Minute), f.good)); err == nil {
			t.Fatal("lower serial accepted")
		}
	})
	t.Run("service restart: memory survives in the key store", func(t *testing.T) {
		needsStore(t)
		dir := t.TempDir()
		f.daemon(t, dir).acceptList(newer)
		if err := f.daemon(t, dir).acceptList(old); err == nil {
			t.Fatal("older list accepted after restart")
		}
	})
	t.Run("deleted cache (servers.json) does not reset it", func(t *testing.T) {
		needsStore(t)
		dir := t.TempDir()
		f.daemon(t, dir).acceptList(newer)
		os.Remove(filepath.Join(dir, "servers.json"))
		if err := f.daemon(t, dir).acceptList(old); err == nil {
			t.Fatal("older list accepted after the cache was deleted")
		}
	})
	t.Run("restored backup of the cache: the old list is still refused", func(t *testing.T) {
		needsStore(t)
		dir := t.TempDir()
		d := f.daemon(t, dir)
		d.acceptList(newer)
		os.WriteFile(filepath.Join(dir, "servers.json"), old, 0o600)
		raw, _ := os.ReadFile(filepath.Join(dir, "servers.json"))
		if err := f.daemon(t, dir).acceptList(raw); err == nil {
			t.Fatal("restored old cache accepted")
		}
	})
	t.Run("list older than its expiry is refused even after a full reset", func(t *testing.T) {
		stale := f.list(t, 1, f.now.Add(-7*time.Hour), f.good)
		if err := f.daemon(t, t.TempDir()).acceptList(stale); err == nil {
			t.Fatal("expired list accepted on a fresh install")
		}
	})
	t.Run("documented limit: wiping the key store too allows a list younger than 6 h", func(t *testing.T) {
		needsStore(t)
		dir := t.TempDir()
		f.daemon(t, dir).acceptList(newer)
		os.RemoveAll(filepath.Join(dir, "secrets")) // needs administrator rights
		if err := f.daemon(t, dir).acceptList(old); err != nil {
			t.Fatalf("expected the documented limitation, got %v", err)
		}
	})
	t.Run("a refused list leaves the memory unchanged", func(t *testing.T) {
		d := f.daemon(t, t.TempDir())
		d.acceptList(newer)
		before, _ := json.Marshal(d.trust)
		d.acceptList(old)
		after, _ := json.Marshal(d.trust)
		if string(before) != string(after) {
			t.Fatal("trust state changed by a refused list")
		}
	})
}

// Blocking the control plane must not freeze the client on an old list:
// past its expiry plus a grace period, connecting fails instead.
func TestExpiredListNotUsedForever(t *testing.T) {
	f := newFixture(t)
	d := f.daemon(t, t.TempDir())
	d.opts.ControlURL = "https://127.0.0.1:1" // nothing listens
	d.http = &http.Client{Timeout: time.Second}
	d.list = &serverlist.List{Serial: 1, GeneratedAt: time.Now().Add(-time.Hour), Expires: time.Now().Add(-time.Minute), Servers: []serverlist.Server{f.good}}
	if err := d.refreshIfStale(context.Background()); err != nil {
		t.Fatalf("within the grace period: %v", err)
	}
	d.list.Expires = time.Now().Add(-listGrace - time.Minute)
	if err := d.refreshIfStale(context.Background()); err == nil {
		t.Fatal("a list expired beyond the grace period was still used")
	}
}
