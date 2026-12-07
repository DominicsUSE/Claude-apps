package serverlist

import (
	"crypto/ed25519"
	"math"
	"testing"
	"time"
)

func keys(k ...ed25519.PublicKey) []ed25519.PublicKey { return k }

// A thief of a root key cannot pre-empt the owner's revoke-root by
// publishing an ordinary revocation list numbered MaxUint64: a root's
// self-revocation is honoured whatever the number (red team B-1).
func TestRootSelfRevocationBeatsHigherNumber(t *testing.T) {
	root := newPKI()
	evil := server("lt-vno-001", keyA)
	root.issue(t, &evil)
	st := &TrustState{}
	attacker := root.revocations(t, func(r *Revocations) { r.Number = math.MaxUint64 })
	l := &List{Servers: []Server{evil}, Revocations: []SignedBlob{attacker}}
	ApplyTrust(l, keys(root.pub), st, now)

	self := root.revocations(t, func(r *Revocations) {
		r.Number, r.RootRevoked = RootRevokedNumber, true
		r.Expires = now.AddDate(100, 0, 0).Unix()
	})
	l2 := &List{Servers: []Server{evil}, Revocations: []SignedBlob{self, attacker}}
	ApplyTrust(l2, keys(root.pub), st, now)
	if !st.RevokedRoots[KeyID(root.pub)] {
		t.Fatal("genuine root self-revocation ignored after a list with a higher number")
	}
	if len(l2.Servers) != 0 {
		t.Fatalf("server certified by a revoked root still listed: %+v", l2.Servers)
	}
}

// Certificate serials are per root: after a root rotation (serials restart
// at 1) a server is still accepted (red team B-3).
func TestNodeSerialIsPerRoot(t *testing.T) {
	oldRoot, newRoot := newPKI(), newPKI()
	s := server("lt-vno-001", keyA)
	oldRoot.serial = 4
	oldRoot.issue(t, &s)
	st := &TrustState{}
	l := &List{Servers: []Server{s}, Revocations: []SignedBlob{oldRoot.revocations(t)}}
	ApplyTrust(l, keys(oldRoot.pub), st, now)
	if len(l.Servers) != 1 {
		t.Fatal("setup")
	}
	s2 := server("lt-vno-001", keyA)
	newRoot.issue(t, &s2)
	l2 := &List{Servers: []Server{s2}, Revocations: []SignedBlob{newRoot.revocations(t)}}
	if dropped := ApplyTrust(l2, keys(newRoot.pub), st, now); len(l2.Servers) != 1 {
		t.Fatalf("server certified by the new root refused: %v", dropped)
	}
	// A replayed older certificate under the same root is still refused.
	old := server("lt-vno-001", keyA)
	oldRoot.serial = 1
	oldRoot.issue(t, &old)
	l3 := &List{Servers: []Server{old}, Revocations: []SignedBlob{oldRoot.revocations(t)}}
	if ApplyTrust(l3, keys(oldRoot.pub), st, now); len(l3.Servers) != 0 {
		t.Fatal("older certificate under the same root accepted")
	}
}

// A second, later revoked root cannot poison the serial floor for a server
// the good root certifies (red team B-3).
func TestRevokedRootCannotPoisonNodeSerial(t *testing.T) {
	good, bad := newPKI(), newPKI()
	s := server("lt-vno-001", keyA)
	bad.serial = math.MaxUint64 - 1
	bad.issue(t, &s)
	st := &TrustState{}
	roots := keys(good.pub, bad.pub)
	l := &List{Servers: []Server{s}, Revocations: []SignedBlob{good.revocations(t), bad.revocations(t)}}
	ApplyTrust(l, roots, st, now)
	revoke := bad.revocations(t, func(r *Revocations) { r.Number, r.RootRevoked = RootRevokedNumber, true })
	s2 := server("lt-vno-001", keyA)
	good.issue(t, &s2)
	l2 := &List{Servers: []Server{s2}, Revocations: []SignedBlob{good.revocations(t), revoke}}
	if dropped := ApplyTrust(l2, roots, st, now); len(l2.Servers) != 1 {
		t.Fatalf("good root's certificate refused after the bad root was revoked: %v", dropped)
	}
}

// One list with an absurd serial (a stolen list key, minutes of control) is
// refused, so it cannot freeze the client's rollback floor (red team B-4/A-1).
func TestImplausibleSerialRefused(t *testing.T) {
	st := &TrustState{}
	poison := &List{Serial: math.MaxUint64, GeneratedAt: now, Expires: now.Add(time.Hour)}
	if err := st.CheckFresh(poison); err == nil {
		t.Fatal("list with serial MaxUint64 accepted")
	}
	good := &List{Serial: uint64(now.UnixMilli()), GeneratedAt: now, Expires: now.Add(time.Hour)}
	if err := st.CheckFresh(good); err != nil {
		t.Fatalf("honest list refused: %v", err)
	}
}
