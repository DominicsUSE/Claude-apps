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

func TestNodeCertificates(t *testing.T) {
	rootPub, rootPriv, _ := ed25519.GenerateKey(nil)
	_, otherPriv, _ := ed25519.GenerateKey(nil)
	now := time.Now()
	good := Server{ID: "lt-vno-001", Country: "LT", PhysicalCountry: "LT", City: "Vilnius", Ownership: "home",
		PublicKey: "yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=", IPv4: "203.0.113.1", Port: 51820}
	good.Cert, good.CertExpires = Certify(good, rootPriv, now.Add(time.Hour))
	roots := []ed25519.PublicKey{rootPub}
	if !CertValid(good, roots, now) {
		t.Fatal("valid certificate rejected")
	}
	moved := good
	moved.IPv4 = "198.51.100.9" // a home server's new address keeps its certificate
	if !CertValid(moved, roots, now) {
		t.Fatal("address change invalidated the certificate")
	}
	cases := map[string]func(*Server){
		"swapped key":       func(s *Server) { s.PublicKey = "HIgo9xNzJMWLKASShiTqIybxZ0U3wGLiUeJ1PKf8ykw=" },
		"relabelled":        func(s *Server) { s.Country = "US" },
		"physically moved":  func(s *Server) { s.PhysicalCountry = "DE" },
		"claimed diskless":  func(s *Server) { s.Diskless = true },
		"changed ownership": func(s *Server) { s.Ownership = "owned" },
		"extended expiry":   func(s *Server) { s.CertExpires += 3600 },
		"no certificate":    func(s *Server) { s.Cert = "" },
		"wrong root":        func(s *Server) { s.Cert, s.CertExpires = Certify(*s, otherPriv, now.Add(time.Hour)) },
	}
	for name, f := range cases {
		s := good
		f(&s)
		if CertValid(s, roots, now) {
			t.Fatalf("%s: accepted", name)
		}
	}
	if CertValid(good, roots, now.Add(2*time.Hour)) {
		t.Fatal("expired certificate accepted")
	}
	rogue := good
	rogue.ID, rogue.Cert = "us-nyc-001", ""
	l := &List{Servers: []Server{good, rogue}}
	if d := KeepCertified(l, roots, now); len(d) != 1 || d[0] != "us-nyc-001" || len(l.Servers) != 1 {
		t.Fatalf("KeepCertified: dropped %v, kept %d", d, len(l.Servers))
	}
	l = &List{Servers: []Server{good, rogue}}
	if KeepCertified(l, nil, now); len(l.Servers) != 2 {
		t.Fatal("without root keys nothing may be dropped")
	}
}
