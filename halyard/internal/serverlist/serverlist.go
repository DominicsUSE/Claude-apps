// Package serverlist is the signed list of VPN servers the control plane
// publishes and the client trusts. The list is signed with Ed25519 so a
// compromised CDN, TLS interception or a tampered cache cannot add a server
// or swap a server's WireGuard key: the client only accepts lists signed by a
// key pinned in its own configuration, and only until the list expires.
package serverlist

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"time"
)

type Server struct {
	ID          string `json:"id"`          // e.g. "lt-vno-001"
	Country     string `json:"country"`     // ISO 3166-1 alpha-2 shown to the user
	CountryName string `json:"countryName"` //
	City        string `json:"city"`
	// PhysicalCountry is where the machine really is. If it differs from
	// Country the location is virtual and the client labels it as such.
	PhysicalCountry string  `json:"physicalCountry"`
	Lat             float64 `json:"lat"`
	Lon             float64 `json:"lon"`
	IPv4            string  `json:"ipv4"`
	IPv6            string  `json:"ipv6,omitempty"`
	Port            int     `json:"port"`
	PublicKey       string  `json:"publicKey"`
	PingPort        int     `json:"pingPort,omitempty"`     // UDP echo for latency probes
	MultihopPort    int     `json:"multihopPort,omitempty"` // this server as exit via another entry
	Provider        string  `json:"provider"`               // hosting company, for transparency
	// Ownership says who controls the machine; see Hostings.
	Ownership    string   `json:"ownership"`
	Load         int      `json:"load"` // 0-100, reported by the node
	CapacityMbps int      `json:"capacityMbps"`
	Protocols    []string `json:"protocols"`
	Diskless     bool     `json:"diskless"` // verified RAM-only boot; false unless proven
	// Cert is an Ed25519 signature by an offline root key over CertMessage:
	// the server's identity, location claims and WireGuard key. Clients that
	// pin root keys accept only certified servers, so whoever controls the
	// (online) control plane cannot add a server, swap a key or move a
	// server to another country on paper.
	Cert        string `json:"cert,omitempty"`
	CertExpires int64  `json:"certExpires,omitempty"` // Unix seconds
}

// CertMessage is what a node certificate signs. The address is left out on
// purpose: home servers change address, and an address alone gains an
// attacker nothing without the server's WireGuard private key.
func CertMessage(s Server, expires int64) []byte {
	return fmt.Appendf(nil, "halyard-node-cert-v1\nid=%s\ncountry=%s\nphysicalCountry=%s\ncity=%s\nownership=%s\ndiskless=%t\npublicKey=%s\nexpires=%d\n",
		s.ID, s.Country, s.PhysicalCountry, s.City, s.Ownership, s.Diskless, s.PublicKey, expires)
}

// Certify signs s with an offline root key.
func Certify(s Server, root ed25519.PrivateKey, expires time.Time) (cert string, exp int64) {
	exp = expires.Unix()
	return base64.StdEncoding.EncodeToString(ed25519.Sign(root, CertMessage(s, exp))), exp
}

// CertValid reports whether s carries an unexpired certificate from one of
// the root keys.
func CertValid(s Server, roots []ed25519.PublicKey, now time.Time) bool {
	sig, err := base64.StdEncoding.DecodeString(s.Cert)
	if err != nil || len(sig) != ed25519.SignatureSize || now.Unix() > s.CertExpires {
		return false
	}
	msg := CertMessage(s, s.CertExpires)
	for _, k := range roots {
		if len(k) == ed25519.PublicKeySize && ed25519.Verify(k, msg, sig) {
			return true
		}
	}
	return false
}

// KeepCertified drops servers without a valid certificate and returns the
// IDs it dropped. With no root keys it keeps everything.
func KeepCertified(l *List, roots []ed25519.PublicKey, now time.Time) (dropped []string) {
	if len(roots) == 0 {
		return nil
	}
	l.Servers = slices.DeleteFunc(l.Servers, func(s Server) bool {
		if CertValid(s, roots, now) {
			return false
		}
		dropped = append(dropped, s.ID)
		return true
	})
	return dropped
}

// Hostings are the allowed Ownership values, shown to the user so they know
// who can see the server's traffic metadata.
var Hostings = map[string]string{
	"home":      "your own hardware on a home connection",
	"owned":     "hardware the operator owns, in a data centre",
	"colocated": "operator-owned hardware in a rented rack",
	"rented":    "a server rented from a hosting company",
	"free-tier": "a provider's free tier (the provider can see metadata; limits may change)",
	"community": "hosted by a named volunteer who agreed to it",
}

// Location is a place shown in the app that cannot be connected to: a
// planned location, or a registered server that is not reporting in. It
// carries no address or key, so a client cannot try to use it.
type Location struct {
	ID          string `json:"id"`
	Country     string `json:"country"`
	CountryName string `json:"countryName"`
	City        string `json:"city"`
	Status      string `json:"status"` // "planned" | "unavailable"
	Ownership   string `json:"ownership,omitempty"`
	Note        string `json:"note,omitempty"`
}

func (s Server) Virtual() bool { return s.PhysicalCountry != "" && s.PhysicalCountry != s.Country }

type List struct {
	Version     int       `json:"version"`
	GeneratedAt time.Time `json:"generatedAt"`
	Expires     time.Time `json:"expires"`
	// Tunnel-side DNS resolver every node runs on its tunnel address.
	DNSv4   string   `json:"dnsV4"`
	DNSv6   string   `json:"dnsV6"`
	Servers []Server `json:"servers"`
	// Unlisted locations are shown separately and never connectable.
	Unlisted []Location `json:"unlisted,omitempty"`
}

type Envelope struct {
	Payload   string `json:"payload"` // base64 JSON of List
	Signature string `json:"signature"`
	KeyID     string `json:"keyId"`
}

func KeyID(pub ed25519.PublicKey) string { return base64.RawURLEncoding.EncodeToString(pub[:8]) }

func Sign(l *List, priv ed25519.PrivateKey) (*Envelope, error) {
	b, err := json.Marshal(l)
	if err != nil {
		return nil, err
	}
	return &Envelope{
		Payload:   base64.StdEncoding.EncodeToString(b),
		Signature: base64.StdEncoding.EncodeToString(ed25519.Sign(priv, b)),
		KeyID:     KeyID(priv.Public().(ed25519.PublicKey)),
	}, nil
}

var ErrExpired = errors.New("server list has expired")

// Verify checks the signature against any of the pinned keys (more than one
// allows signing-key rotation) and rejects expired lists.
func Verify(e *Envelope, pinned []ed25519.PublicKey, now time.Time) (*List, error) {
	payload, err := base64.StdEncoding.DecodeString(e.Payload)
	if err != nil {
		return nil, fmt.Errorf("payload: %w", err)
	}
	sig, err := base64.StdEncoding.DecodeString(e.Signature)
	if err != nil {
		return nil, fmt.Errorf("signature: %w", err)
	}
	ok := false
	for _, k := range pinned {
		if len(k) == ed25519.PublicKeySize && ed25519.Verify(k, payload, sig) {
			ok = true
			break
		}
	}
	if !ok {
		return nil, errors.New("server list signature is not valid for any pinned key")
	}
	var l List
	if err := json.Unmarshal(payload, &l); err != nil {
		return nil, err
	}
	if now.After(l.Expires) {
		return nil, ErrExpired
	}
	// Signed is not the same as well-formed: drop entries a client could
	// misuse (bad ports or addresses) instead of trusting them blindly.
	l.Servers = slices.DeleteFunc(l.Servers, func(s Server) bool {
		bad := func(p int) bool { return p < 0 || p > 65535 }
		_, err := netip.ParseAddr(s.IPv4)
		return err != nil || s.Port < 1 || bad(s.Port) || bad(s.PingPort) || bad(s.MultihopPort)
	})
	return &l, nil
}

func ParsePublicKey(s string) (ed25519.PublicKey, error) {
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil || len(b) != ed25519.PublicKeySize {
		return nil, errors.New("invalid Ed25519 public key")
	}
	return ed25519.PublicKey(b), nil
}

// Tunnel address plan shared by the control plane, nodes and clients.
//
//	10.64.0.0/10, fd68:616c::/64  device addresses (one /32 + /128 each)
//	10.64.0.1,    fd68:616c::1    node gateway and unfiltered resolver
//	10.127.255.N, fd68:616c::53:N resolvers: N=1 unfiltered, 2 ads+trackers, 3 +malware
const (
	GatewayV4 = "10.64.0.1"
	GatewayV6 = "fd68:616c::1"
)

func ResolverV4(level int) string { return fmt.Sprintf("10.127.255.%d", level+1) }
func ResolverV6(level int) string { return fmt.Sprintf("fd68:616c::53:%d", level+1) }
