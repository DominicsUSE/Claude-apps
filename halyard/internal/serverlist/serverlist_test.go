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
	l := &List{Version: 1, Expires: now.Add(time.Hour), Servers: []Server{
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
