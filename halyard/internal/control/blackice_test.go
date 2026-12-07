package control

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

func bogusRevocations(root ed25519.PublicKey, n uint64) serverlist.SignedBlob {
	j, _ := json.Marshal(serverlist.Revocations{Version: 1, Root: serverlist.KeyID(root), Number: n})
	return serverlist.SignedBlob{Data: base64.StdEncoding.EncodeToString(j), Sig: base64.StdEncoding.EncodeToString(make([]byte, 64))}
}

// Without pinned roots the control plane cannot verify a list, but an
// unverifiable upload with a huge number still cannot block the root's
// self-revocation (red team B-2/A-2).
func TestSelfRevocationAlwaysStored(t *testing.T) {
	e := setup(t)
	sess := adminSession(t, e, "opera", "operator")
	pub, priv, _ := ed25519.GenerateKey(nil)
	if c := e.do("PUT", "/v1/admin/revocations", sess, bogusRevocations(pub, ^uint64(0)), nil); c != 204 {
		t.Fatalf("setup upload: %d", c)
	}
	now := time.Now()
	self, _ := serverlist.SignRevocations(serverlist.Revocations{Number: serverlist.RootRevokedNumber, RootRevoked: true,
		IssuedAt: now.Unix(), Expires: now.AddDate(100, 0, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, self, nil); c != 204 {
		t.Fatalf("root self-revocation refused: %d", c)
	}
	ordinary, _ := serverlist.SignRevocations(serverlist.Revocations{Number: ^uint64(0), IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, ordinary, nil); c != 409 {
		t.Fatalf("ordinary list replaced a self-revocation: %d", c)
	}
}

// With pinned roots, an unsigned "revocation list" is refused and cannot
// block genuine ones (red team A-2).
func TestRevocationsVerifiedWithRootKeys(t *testing.T) {
	e := setup(t)
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	_, lpriv, _ := ed25519.GenerateKey(rand.Reader)
	s := New(Config{Pepper: []byte("test-pepper-0123456789"), SigningKey: lpriv, RootKeys: []ed25519.PublicKey{pub}}, e.st)
	e.adm = httptest.NewServer(s.Admin())
	t.Cleanup(e.adm.Close)
	sess := adminSession(t, e, "opera", "operator")
	if c := e.do("PUT", "/v1/admin/revocations", sess, bogusRevocations(pub, ^uint64(0)), nil); c != 400 {
		t.Fatalf("unsigned list with pinned roots: %d", c)
	}
	now := time.Now()
	genuine, _ := serverlist.SignRevocations(serverlist.Revocations{Number: 1, IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, genuine, nil); c != 204 {
		t.Fatalf("genuine list refused: %d", c)
	}
}
