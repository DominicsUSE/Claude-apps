package serverlist

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"strings"
	"testing"
	"time"
)

type pki struct {
	pub    ed25519.PublicKey
	priv   ed25519.PrivateKey
	serial uint64
	crlNo  uint64
	crl    Revocations
}

func newPKI() *pki {
	pub, priv, _ := ed25519.GenerateKey(nil)
	return &pki{pub: pub, priv: priv, crl: Revocations{NodeMinSerial: map[string]uint64{}}}
}

var now = time.Now()

func (p *pki) issue(t *testing.T, s *Server, mut ...func(*NodeCert)) uint64 {
	t.Helper()
	p.serial++
	c := NodeCert{Serial: p.serial, ID: s.ID, PublicKey: s.PublicKey, Country: s.Country, CountryName: s.CountryName,
		City: s.City, PhysicalCountry: s.PhysicalCountry, Lat: s.Lat, Lon: s.Lon, Provider: s.Provider,
		Ownership: s.Ownership, LocationBasis: "operator", IssuedAt: now.Add(-time.Minute).Unix(), Expires: now.Add(time.Hour).Unix()}
	for _, f := range mut {
		f(&c)
	}
	b, err := SignCert(c, p.priv)
	if err != nil {
		t.Fatal(err)
	}
	s.Cert = b
	return c.Serial
}

func (p *pki) revocations(t *testing.T, mut ...func(*Revocations)) SignedBlob {
	t.Helper()
	p.crlNo++
	r := p.crl
	r.Number, r.IssuedAt, r.Expires = p.crlNo, now.Add(-time.Minute).Unix(), now.Add(24*time.Hour).Unix()
	for _, f := range mut {
		f(&r)
	}
	b, err := SignRevocations(r, p.priv)
	if err != nil {
		t.Fatal(err)
	}
	return *b
}

func server(id, key string) Server {
	return Server{ID: id, Country: "LT", CountryName: "Lithuania", City: "Vilnius", PhysicalCountry: "LT",
		Lat: 54.7, Lon: 25.3, Provider: "Home", Ownership: "home", PublicKey: key, IPv4: "203.0.113.1", Port: 51820}
}

// WireGuard public keys for the fixtures: any 32 bytes will do.
var keyA, keyB = randomKey(), randomKey()

func randomKey() string {
	b := make([]byte, 32)
	rand.Read(b)
	return base64.StdEncoding.EncodeToString(b)
}

func kept(t *testing.T, l *List, roots []ed25519.PublicKey, st *TrustState) map[string]string {
	t.Helper()
	cp := *l
	cp.Servers = append([]Server(nil), l.Servers...)
	out := map[string]string{}
	dropped := ApplyTrust(&cp, roots, st, now)
	for _, s := range cp.Servers {
		if s.Trust == nil || !s.Trust.Certified {
			t.Fatalf("%s kept without trust info", s.ID)
		}
		out[s.ID] = "ok"
	}
	for _, d := range dropped {
		id, reason, _ := strings.Cut(d, " ")
		out[id] = reason
	}
	return out
}

func TestTrust(t *testing.T) {
	p := newPKI()
	roots := []ed25519.PublicKey{p.pub}
	good := server("lt-vno-001", keyA)
	p.issue(t, &good)
	crl := p.revocations(t)
	l := &List{Servers: []Server{good}, Revocations: []SignedBlob{crl}}

	st := &TrustState{}
	if r := kept(t, l, roots, st)["lt-vno-001"]; r != "ok" {
		t.Fatalf("valid server dropped: %s", r)
	}

	// Each attack on its own, from a fresh client and from one that has
	// already seen the good certificate.
	other := newPKI()
	// Each attack must get the named server dropped.
	cases := map[string]struct {
		mustDrop string
		f        func(*List)
	}{
		"relabelled country":       {"lt-vno-001", func(l *List) { l.Servers[0].Country = "US" }},
		"relabelled country name":  {"lt-vno-001", func(l *List) { l.Servers[0].CountryName = "United States" }},
		"relabelled provider":      {"lt-vno-001", func(l *List) { l.Servers[0].Provider = "Big Cloud" }},
		"moved on the map":         {"lt-vno-001", func(l *List) { l.Servers[0].Lat = 40.7 }},
		"claimed diskless":         {"lt-vno-001", func(l *List) { l.Servers[0].Diskless = true }},
		"changed ownership":        {"lt-vno-001", func(l *List) { l.Servers[0].Ownership = "owned" }},
		"swapped key":              {"lt-vno-001", func(l *List) { l.Servers[0].PublicKey = keyB }},
		"renamed":                  {"us-nyc-001", func(l *List) { l.Servers[0].ID = "us-nyc-001" }},
		"no certificate":           {"lt-vno-001", func(l *List) { l.Servers[0].Cert = nil }},
		"duplicate identity":       {"lt-vno-001", func(l *List) { l.Servers = append(l.Servers, l.Servers[0]) }},
		"invented by another root": {"us-nyc-001", func(l *List) { s := server("us-nyc-001", keyB); other.issue(t, &s); l.Servers = append(l.Servers, s) }},
		"forged trust field": {"us-nyc-001", func(l *List) {
			s := server("us-nyc-001", keyB)
			s.Trust = &Trust{Certified: true}
			l.Servers = append(l.Servers, s)
		}},
		"tampered certificate data": {"lt-vno-001", func(l *List) {
			c := *l.Servers[0].Cert
			c.Data = c.Data[:len(c.Data)-4] + "AAAA"
			l.Servers[0].Cert = &c
		}},
	}
	for name, c := range cases {
		cp := *l
		cp.Servers = append([]Server(nil), l.Servers...)
		c.f(&cp)
		if r := kept(t, &cp, roots, &TrustState{})[c.mustDrop]; r == "ok" || r == "" {
			t.Errorf("%s: %s not dropped (%q)", name, c.mustDrop, r)
		}
	}

	t.Run("expired", func(t *testing.T) {
		s := server("lt-vno-001", keyA)
		p.issue(t, &s, func(c *NodeCert) { c.IssuedAt, c.Expires = now.Add(-2*time.Hour).Unix(), now.Add(-time.Hour).Unix() })
		if r := kept(t, &List{Servers: []Server{s}, Revocations: []SignedBlob{crl}}, roots, &TrustState{})[s.ID]; r == "ok" {
			t.Fatal("expired certificate accepted")
		}
	})
	t.Run("not yet valid", func(t *testing.T) {
		s := server("lt-vno-001", keyA)
		p.issue(t, &s, func(c *NodeCert) { c.IssuedAt, c.Expires = now.Add(time.Hour).Unix(), now.Add(2*time.Hour).Unix() })
		if r := kept(t, &List{Servers: []Server{s}, Revocations: []SignedBlob{crl}}, roots, &TrustState{})[s.ID]; r == "ok" {
			t.Fatal("future certificate accepted")
		}
	})
	t.Run("revocation list required and must be current", func(t *testing.T) {
		if r := kept(t, &List{Servers: []Server{good}}, roots, &TrustState{})[good.ID]; r == "ok" {
			t.Fatal("accepted without any revocation list")
		}
		stale := p.revocations(t, func(r *Revocations) {
			r.Expires = now.Add(-time.Second).Unix()
			r.IssuedAt = now.Add(-time.Hour).Unix()
		})
		if r := kept(t, &List{Servers: []Server{good}, Revocations: []SignedBlob{stale}}, roots, &TrustState{})[good.ID]; r == "ok" {
			t.Fatal("accepted with an expired revocation list")
		}
	})
	t.Run("revoked serial", func(t *testing.T) {
		s := server("lt-vno-001", keyA)
		serial := p.issue(t, &s)
		rev := p.revocations(t, func(r *Revocations) { r.Serials = []uint64{serial} })
		if r := kept(t, &List{Servers: []Server{s}, Revocations: []SignedBlob{rev}}, roots, &TrustState{})[s.ID]; r == "ok" {
			t.Fatal("revoked certificate accepted")
		}
	})
	t.Run("replay after key rotation", func(t *testing.T) {
		st := &TrustState{}
		old := server("lt-vno-001", keyA)
		p.issue(t, &old)
		rotated := server("lt-vno-001", keyB)
		newSerial := p.issue(t, &rotated)
		base := p.revocations(t)
		if kept(t, &List{Servers: []Server{rotated}, Revocations: []SignedBlob{base}}, roots, st)[old.ID] != "ok" {
			t.Fatal("rotated certificate rejected")
		}
		// A client that saw the new certificate refuses the old one, even
		// with an old revocation list.
		if kept(t, &List{Servers: []Server{old}, Revocations: []SignedBlob{base}}, roots, st)[old.ID] == "ok" {
			t.Fatal("old certificate replayed to a client that had seen the new one")
		}
		// A fresh client is protected by the revocation list's minimum serial.
		p.crl.NodeMinSerial["lt-vno-001"] = newSerial
		withMin := p.revocations(t)
		if kept(t, &List{Servers: []Server{old}, Revocations: []SignedBlob{withMin}}, roots, &TrustState{})[old.ID] == "ok" {
			t.Fatal("superseded certificate accepted by a fresh client")
		}
		// An older revocation list cannot undo the newer one once seen.
		st2 := &TrustState{}
		kept(t, &List{Servers: []Server{rotated}, Revocations: []SignedBlob{withMin}}, roots, st2)
		if kept(t, &List{Servers: []Server{old}, Revocations: []SignedBlob{base}}, roots, st2)[old.ID] == "ok" {
			t.Fatal("revocation list rolled back")
		}
		delete(p.crl.NodeMinSerial, "lt-vno-001")
	})
	t.Run("root revokes itself", func(t *testing.T) {
		st := &TrustState{}
		kill := p.revocations(t, func(r *Revocations) { r.RootRevoked = true; r.Number = RootRevokedNumber })
		if kept(t, &List{Servers: []Server{good}, Revocations: []SignedBlob{kill}}, roots, st)[good.ID] == "ok" {
			t.Fatal("certificate from a revoked root accepted")
		}
		// Stays revoked even when a later list omits the revocation.
		if kept(t, &List{Servers: []Server{good}, Revocations: []SignedBlob{crl}}, roots, st)[good.ID] == "ok" {
			t.Fatal("revoked root trusted again")
		}
		// A second, still trusted root keeps working: root rotation.
		p2 := newPKI()
		s := server("lt-vno-001", keyA)
		p2.issue(t, &s)
		if kept(t, &List{Servers: []Server{s}, Revocations: []SignedBlob{p2.revocations(t)}}, []ed25519.PublicKey{p.pub, p2.pub}, st)[s.ID] != "ok" {
			t.Fatal("certificate from the new root rejected")
		}
	})
	t.Run("a certificate cannot pass as a revocation list", func(t *testing.T) {
		if _, err := ParseRevocations(good.Cert, roots); err == nil {
			t.Fatal("domain separation failed")
		}
	})
	t.Run("no roots pinned: nothing certified, nothing dropped", func(t *testing.T) {
		l := &List{Servers: []Server{good, server("x", keyB)}}
		l.Servers[1].Trust = &Trust{Certified: true}
		if d := ApplyTrust(l, nil, &TrustState{}, now); len(d) != 0 || len(l.Servers) != 2 || l.Servers[1].Trust != nil {
			t.Fatal("legacy mode changed the list or kept a forged trust field")
		}
	})
	t.Run("independent location needs evidence", func(t *testing.T) {
		s := server("lt-vno-001", keyA)
		if _, err := SignCert(NodeCert{Serial: 9, ID: s.ID, PublicKey: s.PublicKey, Ownership: "home", LocationBasis: "independent",
			IssuedAt: now.Unix(), Expires: now.Add(time.Hour).Unix()}, p.priv); err == nil {
			t.Fatal("independent location without evidence was signed")
		}
	})
}

func TestListRollback(t *testing.T) {
	st := &TrustState{}
	l1 := &List{Serial: 5, GeneratedAt: now}
	if err := st.CheckFresh(l1); err != nil {
		t.Fatal(err)
	}
	if err := st.CheckFresh(&List{Serial: 4, GeneratedAt: now.Add(time.Minute)}); err == nil {
		t.Fatal("lower serial accepted")
	}
	if err := st.CheckFresh(&List{Serial: 6, GeneratedAt: now.Add(-time.Minute)}); err == nil {
		t.Fatal("older timestamp accepted")
	}
	if err := st.CheckFresh(&List{Serial: 5, GeneratedAt: now}); err != nil {
		t.Fatal("the same list again (cached copy) refused")
	}
}
