package serverlist

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"strings"
	"testing"
	"time"
)

func TestSignVerify(t *testing.T) {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	other, _, _ := ed25519.GenerateKey(rand.Reader)
	now := time.Now()
	l := &List{Version: 1, GeneratedAt: now, Expires: now.Add(time.Hour), Servers: []Server{
		{ID: "lt-vno-001", Country: "LT", PublicKey: "k", IPv4: "192.0.2.1", Port: 51820},
		{ID: "bad-port", Country: "LT", PublicKey: "k", IPv4: "192.0.2.2", Port: 70000},
		{ID: "bad-ip", Country: "LT", PublicKey: "k", IPv4: "not-an-ip", Port: 51820},
	}}
	env, err := Sign(l, priv)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := Verify(env, []ed25519.PublicKey{other, pub}, now); err != nil || len(got.Servers) != 1 || got.Servers[0].ID != "lt-vno-001" {
		t.Fatalf("verify: %v", err)
	}
	if _, err := Verify(env, []ed25519.PublicKey{other}, now); err == nil {
		t.Fatal("accepted list signed by an unpinned key")
	}
	if _, err := Verify(env, []ed25519.PublicKey{pub}, now.Add(2*time.Hour)); err != ErrExpired {
		t.Fatalf("expired list accepted: %v", err)
	}
	// Tamper: swap a server's key inside the payload.
	raw, _ := base64.StdEncoding.DecodeString(env.Payload)
	env.Payload = base64.StdEncoding.EncodeToString([]byte(strings.Replace(string(raw), `"publicKey":"k"`, `"publicKey":"evil"`, 1)))
	if _, err := Verify(env, []ed25519.PublicKey{pub}, now); err == nil {
		t.Fatal("tampered list accepted")
	}
}

func TestVirtual(t *testing.T) {
	if (Server{Country: "LT", PhysicalCountry: "LT"}).Virtual() {
		t.Fatal("physical marked virtual")
	}
	if !(Server{Country: "RU", PhysicalCountry: "FI"}).Virtual() {
		t.Fatal("virtual not detected")
	}
}

// A list's lifetime is checked against its own times, whatever the
// verifier's clock says: no list valid for years, none that ends before
// it starts.
func TestListLifetimeCapped(t *testing.T) {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	now := time.Now()
	for name, l := range map[string]*List{
		"years":     {GeneratedAt: now, Expires: now.AddDate(5, 0, 0)},
		"31 days":   {GeneratedAt: now, Expires: now.Add(MaxListLifetime + time.Hour)},
		"backwards": {GeneratedAt: now, Expires: now.Add(-time.Hour)},
		"no start":  {Expires: now.Add(time.Hour)},
	} {
		env, _ := Sign(l, priv)
		if _, err := Verify(env, []ed25519.PublicKey{pub}, now.Add(-2*time.Hour)); err == nil {
			t.Errorf("%s: accepted", name)
		}
		if _, err := VerifySignature(env, []ed25519.PublicKey{pub}); err == nil {
			t.Errorf("%s: accepted by VerifySignature", name)
		}
	}
	env, _ := Sign(&List{GeneratedAt: now, Expires: now.Add(MaxListLifetime)}, priv)
	if _, err := Verify(env, []ed25519.PublicKey{pub}, now); err != nil {
		t.Fatalf("30-day list refused: %v", err)
	}
	// Expired but genuine: Verify refuses it, VerifySignature accepts it
	// (for the kill switch's allow list only).
	old, _ := Sign(&List{GeneratedAt: now.AddDate(0, -2, 0), Expires: now.AddDate(0, -2, 1)}, priv)
	if _, err := Verify(old, []ed25519.PublicKey{pub}, now); err != ErrExpired {
		t.Fatalf("expired list: %v", err)
	}
	if _, err := VerifySignature(old, []ed25519.PublicKey{pub}); err != nil {
		t.Fatal(err)
	}
}
