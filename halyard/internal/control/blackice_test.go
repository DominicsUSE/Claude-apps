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
	sess := adminSession(t, e, "opera", "owner")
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
	sess := adminSession(t, e, "opera", "owner")
	if c := e.do("PUT", "/v1/admin/revocations", sess, bogusRevocations(pub, ^uint64(0)), nil); c != 400 {
		t.Fatalf("unsigned list with pinned roots: %d", c)
	}
	now := time.Now()
	genuine, _ := serverlist.SignRevocations(serverlist.Revocations{Number: 1, IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, genuine, nil); c != 204 {
		t.Fatalf("genuine list refused: %d", c)
	}
	// A verified self-revocation is final.
	self, _ := serverlist.SignRevocations(serverlist.Revocations{Number: serverlist.RootRevokedNumber, RootRevoked: true,
		IssuedAt: now.Unix(), Expires: now.AddDate(100, 0, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, self, nil); c != 204 {
		t.Fatalf("self-revocation refused: %d", c)
	}
	ordinary, _ := serverlist.SignRevocations(serverlist.Revocations{Number: ^uint64(0), IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, ordinary, nil); c != 409 {
		t.Fatalf("ordinary list replaced a verified self-revocation: %d", c)
	}
}

// Without -roots, an unsigned "root revoked" blob does not lock the root out:
// a later genuine list with a higher number still replaces it (red team H-3).
func TestUnsignedSelfRevocationDoesNotLockRoot(t *testing.T) {
	e := setup(t)
	sess := adminSession(t, e, "opera", "owner")
	pub, priv, _ := ed25519.GenerateKey(nil)
	j, _ := json.Marshal(serverlist.Revocations{Version: 1, Root: serverlist.KeyID(pub), Number: 1, RootRevoked: true})
	fake := serverlist.SignedBlob{Data: base64.StdEncoding.EncodeToString(j), Sig: base64.StdEncoding.EncodeToString(make([]byte, 64))}
	if c := e.do("PUT", "/v1/admin/revocations", sess, fake, nil); c != 204 {
		t.Fatalf("fake: %d", c)
	}
	now := time.Now()
	genuine, _ := serverlist.SignRevocations(serverlist.Revocations{Number: uint64(now.Unix()), IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	if c := e.do("PUT", "/v1/admin/revocations", sess, genuine, nil); c != 204 {
		t.Fatalf("genuine list after an unsigned self-revocation: %d", c)
	}
}

// Junk logins from the shared loopback address do not keep a real admin
// with the right token out (red team H-7).
func TestJunkLoginsDoNotLockOutAdmins(t *testing.T) {
	e := setup(t)
	tok, secret, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), "alice", "owner")
	if err != nil {
		t.Fatal(err)
	}
	for range 10 {
		e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "nobody", "Token": "junk", "TOTP": "000000"}, nil)
	}
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "alice", "Token": tok, "TOTP": TOTPCode(secret, time.Now())}, nil); c != 200 {
		t.Fatalf("real owner after junk logins: %d", c)
	}
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "nobody", "Token": "junk", "TOTP": "000000"}, nil); c != 429 {
		t.Fatalf("junk logins not limited: %d", c)
	}
}
