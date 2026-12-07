package serverlist

// Server identity certificates (version 2) and revocation lists.
//
// Two keys sign different things:
//
//   - The online list key (on the control plane) signs the server list every
//     few hours: addresses, ports, load. It must be online, so it is the
//     weaker key.
//   - An offline root key (never on a server; see cmd/halyard-root) signs
//     each server's identity and the claims shown to users, and the
//     revocation list for its own certificates.
//
// A client that pins root keys takes every claim it shows (country, city,
// provider, hosting type, diskless) from the root-signed certificate and
// refuses a server whose list entry disagrees with it. A taken-over control
// plane can still withhold servers or revocation lists, but it cannot invent
// a trusted server, move one to another country on paper, or give a
// server's name to a different WireGuard key.
//
// A signature proves who approved a claim, not that the claim is true. That
// is why each certificate also says how its location is known
// (LocationBasis): the app shows the author and basis of the claim and never
// presents an operator's statement as an independent verification.

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
	"time"
)

const (
	CertVersion       = 2
	RevocationVersion = 1

	certDomain       = "halyard-node-cert-v2"
	revocationDomain = "halyard-revocations-v1"

	// Clock skew tolerated on IssuedAt.
	clockSkew = 10 * time.Minute
	// A self-revocation of a root supersedes any revocation list it signed.
	RootRevokedNumber = uint64(1) << 62
)

// Location bases: how the operator who signed the certificate says they know
// where the server is. "independent" means the operator states that someone
// independent checked it and names the evidence; it is still the operator's
// statement, signed by their root key, not a check Halyard can make.
var LocationBases = map[string]string{
	"operator":    "declared by the operator",
	"provider":    "declared by the hosting provider (as relayed by the operator)",
	"independent": "independently checked, according to the operator (see evidence)",
	"unknown":     "not known",
}

// SignedBlob carries a root-signed JSON document.
type SignedBlob struct {
	Data string `json:"data"` // base64 JSON
	Sig  string `json:"sig"`  // base64 Ed25519 over domain || 0x00 || JSON
}

// NodeCert is what a root key certifies about one server.
type NodeCert struct {
	Version int    `json:"version"`
	Serial  uint64 `json:"serial"` // unique per root, increasing
	Root    string `json:"root"`   // KeyID of the issuing root
	ID      string `json:"id"`
	// Identity: the WireGuard public key. Only the holder of the matching
	// private key can complete a WireGuard handshake as this server, so the
	// handshake itself is the proof of possession.
	PublicKey string `json:"publicKey"`

	Country         string  `json:"country"` // shown to the user
	CountryName     string  `json:"countryName"`
	City            string  `json:"city"`
	PhysicalCountry string  `json:"physicalCountry"` // claimed location of the machine
	Lat             float64 `json:"lat"`
	Lon             float64 `json:"lon"`
	// LocationBasis is a key of LocationBases; LocationEvidence is free text
	// (for example "provider's data centre list, checked 2026-11").
	LocationBasis    string `json:"locationBasis"`
	LocationEvidence string `json:"locationEvidence,omitempty"`
	Provider         string `json:"provider"`
	Ownership        string `json:"ownership"` // a key of Hostings
	// Diskless is the operator's declaration that the server boots without
	// persistent storage. Nothing in Halyard can verify it remotely.
	Diskless bool `json:"diskless"`

	IssuedAt int64 `json:"issuedAt"` // Unix seconds
	Expires  int64 `json:"expires"`
}

// Revocations is a root's revocation list. Clients require a current one
// for every root they trust: an operator re-signs it at least every
// Expires-IssuedAt (90 days by default), so a control plane that withholds
// a newer list can delay a revocation by at most that long.
type Revocations struct {
	Version  int    `json:"version"`
	Root     string `json:"root"`
	Number   uint64 `json:"number"` // increasing; older lists are ignored
	IssuedAt int64  `json:"issuedAt"`
	Expires  int64  `json:"expires"`
	// Serials of certificates this root revokes.
	Serials []uint64 `json:"serials,omitempty"`
	// NodeMinSerial: for a server ID, certificates with a lower serial are
	// no longer valid. Set on every re-issue, so an old certificate (an old
	// key, an old location) cannot be replayed after rotation.
	NodeMinSerial map[string]uint64 `json:"nodeMinSerial,omitempty"`
	// RootRevoked: this root revokes itself (it was lost or exposed).
	// Clients stop trusting it for good, before their pinned keys change.
	RootRevoked bool `json:"rootRevoked,omitempty"`
}

// Trust is what the client worked out about a server; it is never taken
// from the list (ApplyTrust overwrites it).
type Trust struct {
	Certified        bool   `json:"certified"`
	Root             string `json:"root,omitempty"`
	Serial           uint64 `json:"serial,omitempty"`
	Expires          int64  `json:"expires,omitempty"`
	LocationBasis    string `json:"locationBasis,omitempty"`
	LocationEvidence string `json:"locationEvidence,omitempty"`
}

func signBlob(domain string, v any, k ed25519.PrivateKey) (*SignedBlob, error) {
	b, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	msg := append([]byte(domain+"\x00"), b...)
	return &SignedBlob{Data: base64.StdEncoding.EncodeToString(b), Sig: base64.StdEncoding.EncodeToString(ed25519.Sign(k, msg))}, nil
}

// openBlob returns the JSON if one of the keys signed it for this domain,
// and which key did.
func openBlob(domain string, b *SignedBlob, keys []ed25519.PublicKey) ([]byte, ed25519.PublicKey, error) {
	if b == nil {
		return nil, nil, errors.New("no certificate")
	}
	data, err := base64.StdEncoding.DecodeString(b.Data)
	if err != nil {
		return nil, nil, errors.New("malformed data")
	}
	sig, err := base64.StdEncoding.DecodeString(b.Sig)
	if err != nil || len(sig) != ed25519.SignatureSize {
		return nil, nil, errors.New("malformed signature")
	}
	msg := append([]byte(domain+"\x00"), data...)
	for _, k := range keys {
		if len(k) == ed25519.PublicKeySize && ed25519.Verify(k, msg, sig) {
			return data, k, nil
		}
	}
	return nil, nil, errors.New("not signed by a trusted root")
}

func strictJSON(data []byte, v any) error {
	d := json.NewDecoder(strings.NewReader(string(data)))
	d.DisallowUnknownFields()
	return d.Decode(v)
}

// SignCert signs c (Version and Root are filled in).
func SignCert(c NodeCert, root ed25519.PrivateKey) (*SignedBlob, error) {
	c.Version = CertVersion
	c.Root = KeyID(root.Public().(ed25519.PublicKey))
	if err := c.check(); err != nil {
		return nil, err
	}
	return signBlob(certDomain, c, root)
}

// SignRevocations signs r (Version and Root are filled in).
func SignRevocations(r Revocations, root ed25519.PrivateKey) (*SignedBlob, error) {
	r.Version = RevocationVersion
	r.Root = KeyID(root.Public().(ed25519.PublicKey))
	if r.Expires <= r.IssuedAt {
		return nil, errors.New("revocation list must expire after it is issued")
	}
	return signBlob(revocationDomain, r, root)
}

func (c *NodeCert) check() error {
	switch {
	case c.ID == "" || c.PublicKey == "":
		return errors.New("certificate needs an id and a public key")
	case c.Serial == 0:
		return errors.New("certificate needs a serial number")
	case c.Expires <= c.IssuedAt:
		return errors.New("certificate must expire after it is issued")
	case LocationBases[c.LocationBasis] == "":
		return fmt.Errorf("location basis %q: use operator, provider, independent or unknown", c.LocationBasis)
	case c.LocationBasis == "independent" && strings.TrimSpace(c.LocationEvidence) == "":
		return errors.New("an independently checked location needs evidence (who checked it and how)")
	case Hostings[c.Ownership] == "":
		return fmt.Errorf("ownership %q is not one of the known hosting types", c.Ownership)
	}
	return nil
}

// ParseCert verifies a certificate against the given roots and returns it
// with the key that signed it.
func ParseCert(b *SignedBlob, roots []ed25519.PublicKey) (*NodeCert, ed25519.PublicKey, error) {
	data, k, err := openBlob(certDomain, b, roots)
	if err != nil {
		return nil, nil, err
	}
	var c NodeCert
	if err := strictJSON(data, &c); err != nil {
		return nil, nil, fmt.Errorf("certificate: %w", err)
	}
	if c.Version != CertVersion {
		return nil, nil, fmt.Errorf("certificate version %d is not supported", c.Version)
	}
	if c.Root != KeyID(k) {
		return nil, nil, errors.New("certificate names a different root than the one that signed it")
	}
	if err := c.check(); err != nil {
		return nil, nil, err
	}
	return &c, k, nil
}

// ParseRevocations verifies a revocation list against the given roots.
func ParseRevocations(b *SignedBlob, roots []ed25519.PublicKey) (*Revocations, error) {
	data, k, err := openBlob(revocationDomain, b, roots)
	if err != nil {
		return nil, err
	}
	var r Revocations
	if err := strictJSON(data, &r); err != nil {
		return nil, fmt.Errorf("revocation list: %w", err)
	}
	if r.Version != RevocationVersion {
		return nil, fmt.Errorf("revocation list version %d is not supported", r.Version)
	}
	if r.Root != KeyID(k) {
		return nil, errors.New("revocation list names a different root than the one that signed it")
	}
	return &r, nil
}

// TrustState is what a client remembers between lists so that a control
// plane (or anyone replaying old data) cannot take it backwards. The daemon
// keeps it in its protected key store.
type TrustState struct {
	ListSerial      uint64                `json:"listSerial"`
	ListGeneratedAt time.Time             `json:"listGeneratedAt"`
	Revocations     map[string]SignedBlob `json:"revocations,omitempty"` // newest accepted, by root ID
	RevokedRoots    map[string]bool       `json:"revokedRoots,omitempty"`
	// NodeSerial is the highest certificate serial accepted per root and
	// server ("rootID|serverID"). Serials are numbered per root, so a
	// floor shared between roots would refuse a new root's first
	// certificates after a rotation, and let a compromised root (serial
	// near the maximum) block a server's certificates from every other
	// root for good. Entries in the older per-server format are dropped.
	NodeSerial map[string]uint64 `json:"nodeSerial,omitempty"`
}

func nodeSerialKey(root, id string) string { return root + "|" + id }

// maxSerialAhead is how far a list's serial may run ahead of its own
// GeneratedAt in milliseconds. The control plane uses max(previous+1, now in
// ms), so honest serials stay at or just above that; a serial near the
// maximum (from a stolen list key) would otherwise make every later list
// look like a rollback for good.
const maxSerialAhead = 24 * 60 * 60 * 1000

// ErrRollback is returned for a list older than one already accepted.
var ErrRollback = errors.New("server list is older than the one already in use (possible replay)")

// CheckFresh refuses a list that goes backwards and records it otherwise.
// Call it only after the list's signature has been verified.
func (st *TrustState) CheckFresh(l *List) error {
	if ms := l.GeneratedAt.UnixMilli(); ms > 0 && l.Serial > uint64(ms)+maxSerialAhead {
		return fmt.Errorf("server list serial %d is implausibly far ahead of its date", l.Serial)
	}
	if l.Serial < st.ListSerial || l.GeneratedAt.Before(st.ListGeneratedAt) {
		return ErrRollback
	}
	st.ListSerial, st.ListGeneratedAt = l.Serial, l.GeneratedAt
	return nil
}

func (st *TrustState) init() {
	if st.Revocations == nil {
		st.Revocations = map[string]SignedBlob{}
	}
	if st.RevokedRoots == nil {
		st.RevokedRoots = map[string]bool{}
	}
	if st.NodeSerial == nil {
		st.NodeSerial = map[string]uint64{}
	}
	for k := range st.NodeSerial {
		if !strings.Contains(k, "|") {
			delete(st.NodeSerial, k)
		}
	}
}

// ApplyTrust keeps only servers whose certificate is valid under the pinned
// roots, the newest revocation lists and what st remembers; it copies the
// certified claims into each kept server's Trust and updates st. With no
// roots pinned it keeps every server and marks none as certified.
func ApplyTrust(l *List, roots []ed25519.PublicKey, st *TrustState, now time.Time) (dropped []string) {
	for i := range l.Servers {
		l.Servers[i].Trust = nil // never from the list
	}
	if len(roots) == 0 {
		return nil
	}
	st.init()
	// Newest revocation list per root: what the list brings or what we kept.
	for _, b := range l.Revocations {
		r, err := ParseRevocations(&b, roots)
		if err != nil {
			continue
		}
		// A root's self-revocation counts whatever its number: someone
		// holding a stolen root key could otherwise sign an ordinary list
		// with a higher number and keep the revocation from taking effect.
		if r.RootRevoked {
			st.RevokedRoots[r.Root] = true
		}
		if old, ok := st.Revocations[r.Root]; ok {
			if prev, err := ParseRevocations(&old, roots); err == nil && prev.Number >= r.Number {
				continue
			}
		}
		st.Revocations[r.Root] = b
	}
	crl := map[string]*Revocations{}
	for id, b := range st.Revocations {
		if r, err := ParseRevocations(&b, roots); err == nil {
			if r.RootRevoked {
				st.RevokedRoots[id] = true
			}
			crl[id] = r
		}
	}
	var trusted []ed25519.PublicKey
	for _, k := range roots {
		if !st.RevokedRoots[KeyID(k)] {
			trusted = append(trusted, k)
		}
	}

	seenID, seenKey := map[string]int{}, map[string]int{}
	for _, s := range l.Servers {
		seenID[s.ID]++
		seenKey[s.PublicKey]++
	}
	l.Servers = slices.DeleteFunc(l.Servers, func(s Server) bool {
		reason := ""
		c, _, err := ParseCert(s.Cert, trusted)
		switch {
		case err != nil:
			reason = err.Error()
		case seenID[s.ID] > 1 || seenKey[s.PublicKey] > 1:
			reason = "duplicate server ID or key in the list"
		default:
			reason = c.validFor(s, crl[c.Root], st, now)
		}
		if reason != "" {
			dropped = append(dropped, s.ID+" ("+reason+")")
			return true
		}
		return false
	})
	for i := range l.Servers {
		c, _, _ := ParseCert(l.Servers[i].Cert, trusted)
		if k := nodeSerialKey(c.Root, c.ID); c.Serial > st.NodeSerial[k] {
			st.NodeSerial[k] = c.Serial
		}
		l.Servers[i].Trust = &Trust{Certified: true, Root: c.Root, Serial: c.Serial, Expires: c.Expires,
			LocationBasis: c.LocationBasis, LocationEvidence: c.LocationEvidence}
	}
	return dropped
}

// validFor returns why c does not certify s, or "".
func (c *NodeCert) validFor(s Server, r *Revocations, st *TrustState, now time.Time) string {
	switch {
	case now.Unix() > c.Expires:
		return "certificate expired"
	case now.Add(clockSkew).Unix() < c.IssuedAt:
		return "certificate not valid yet"
	case r == nil:
		return "no revocation list from root " + c.Root
	case now.Unix() > r.Expires:
		return "revocation list from root " + c.Root + " expired"
	case slices.Contains(r.Serials, c.Serial):
		return "certificate revoked"
	case c.Serial < r.NodeMinSerial[c.ID]:
		return "certificate superseded by a newer one"
	case c.Serial < st.NodeSerial[nodeSerialKey(c.Root, c.ID)]:
		return "older certificate than one already seen (replay)"
	case c.ID != s.ID || c.PublicKey != s.PublicKey:
		return "certificate is for a different server or key"
	case c.Country != s.Country || c.CountryName != s.CountryName || c.City != s.City ||
		c.PhysicalCountry != s.PhysicalCountry || c.Provider != s.Provider ||
		c.Ownership != s.Ownership || c.Diskless != s.Diskless || c.Lat != s.Lat || c.Lon != s.Lon:
		return "list entry disagrees with its certificate (relabelled)"
	}
	return ""
}

// PeekCert decodes a certificate WITHOUT checking its signature. Only for
// the control plane, which copies the claims into its list so that list and
// certificate agree; clients always use ParseCert.
func PeekCert(b *SignedBlob) (*NodeCert, error) {
	data, err := base64.StdEncoding.DecodeString(b.Data)
	if err != nil {
		return nil, err
	}
	var c NodeCert
	if err := strictJSON(data, &c); err != nil {
		return nil, err
	}
	return &c, c.check()
}

// PeekRevocations decodes a revocation list WITHOUT checking its signature
// (control plane bookkeeping only).
func PeekRevocations(b *SignedBlob) (*Revocations, error) {
	data, err := base64.StdEncoding.DecodeString(b.Data)
	if err != nil {
		return nil, err
	}
	var r Revocations
	return &r, strictJSON(data, &r)
}

// ClaimsInto copies a certificate's displayed claims into s.
func (c *NodeCert) ClaimsInto(s *Server) {
	s.Country, s.CountryName, s.City, s.PhysicalCountry = c.Country, c.CountryName, c.City, c.PhysicalCountry
	s.Lat, s.Lon, s.Provider, s.Ownership, s.Diskless = c.Lat, c.Lon, c.Provider, c.Ownership, c.Diskless
}
