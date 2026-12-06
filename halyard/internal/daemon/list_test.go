package daemon

import (
	"crypto/ed25519"
	"encoding/json"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

func signed(t *testing.T, priv ed25519.PrivateKey, at time.Time, servers ...serverlist.Server) []byte {
	env, err := serverlist.Sign(&serverlist.List{GeneratedAt: at, Expires: at.Add(6 * time.Hour), Servers: servers}, priv)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(env)
	return b
}

// A compromised control plane can sign lists, but cannot certify servers:
// with root keys pinned, an uncertified server is ignored. And a replayed
// older list is refused.
func TestAcceptListCertificatesAndRollback(t *testing.T) {
	listPub, listPriv, _ := ed25519.GenerateKey(nil)
	rootPub, rootPriv, _ := ed25519.GenerateKey(nil)
	now := time.Now()
	good := serverlist.Server{ID: "lt-vno-001", Country: "LT", PhysicalCountry: "LT", City: "Vilnius", Ownership: "home",
		PublicKey: "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=", IPv4: "203.0.113.1", Port: 51820}
	good.Cert, good.CertExpires = serverlist.Certify(good, rootPriv, now.Add(24*time.Hour))
	rogue := serverlist.Server{ID: "us-nyc-001", Country: "US", PhysicalCountry: "US", City: "New York", Ownership: "rented",
		PublicKey: "HIgo9xNzJMWLKASShiTqIybxZ0U3wGLiUeJ1PKf8ykw=", IPv4: "198.51.100.7", Port: 51820}

	d := &Daemon{opts: Options{PinnedKeys: []ed25519.PublicKey{listPub}, RootKeys: []ed25519.PublicKey{rootPub}}}
	if err := d.acceptList(signed(t, listPriv, now, good, rogue)); err != nil {
		t.Fatal(err)
	}
	if len(d.list.Servers) != 1 || d.list.Servers[0].ID != "lt-vno-001" {
		t.Fatalf("servers: %+v", d.list.Servers)
	}
	if err := d.acceptList(signed(t, listPriv, now.Add(-time.Minute), good, rogue)); err == nil {
		t.Fatal("older list accepted")
	}
	if err := d.acceptList(signed(t, listPriv, now.Add(time.Minute), good)); err != nil {
		t.Fatalf("newer list refused: %v", err)
	}
}
