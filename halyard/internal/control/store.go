package control

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"sync"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

// What the control plane stores, and what it deliberately does not:
//
//   - Accounts are keyed by HMAC(pepper, account number). The number itself is
//     shown once to the user and never stored. No email, name or payment data.
//   - Devices: WireGuard public key, assigned tunnel addresses, the account
//     HMAC (needed for the device limit and revocation) and the creation
//     *date* (no time of day).
//   - No record of which server a device connects to, when, from which IP,
//     or how much traffic it uses: the control plane never sees connections.
//     Every node receives every device key, so nodes cannot tell accounts apart.
//
// The store is a single JSON file written atomically. That suits a small
// network; the Store interface boundary is where a Postgres backend goes.

type Account struct {
	Created string   `json:"created"` // YYYY-MM-DD
	Devices []string `json:"devices"` // WireGuard public keys
}

type Device struct {
	Account string `json:"account"` // account HMAC
	Index   uint32 `json:"index"`
	Created string `json:"created"`
}

type Node struct {
	serverlist.Server
	TokenHash     string    `json:"tokenHash"`
	Enabled       bool      `json:"enabled"`
	LastHeartbeat time.Time `json:"lastHeartbeat"`
	// DynamicAddress lets the node report a new public address (home
	// connections without a fixed IP). Off by default; changes are audited.
	DynamicAddress bool `json:"dynamicAddress"`
	Peers          int  `json:"peers"`
}

type Admin struct {
	Role       string `json:"role"`
	TokenHash  string `json:"tokenHash"`
	TOTPSecret string `json:"totpSecret"`
}

type AuditEntry struct {
	Time   time.Time `json:"time"`
	Actor  string    `json:"actor"`
	Action string    `json:"action"`
	Target string    `json:"target"`
	Prev   string    `json:"prev"`
	Hash   string    `json:"hash"`
}

type data struct {
	NextIndex uint32                          `json:"nextIndex"`
	Accounts  map[string]*Account             `json:"accounts"`
	Devices   map[string]*Device              `json:"devices"`
	Nodes     map[string]*Node                `json:"nodes"`
	Admins    map[string]*Admin               `json:"admins"`
	Audit     []AuditEntry                    `json:"audit"`
	Revision  uint64                          `json:"revision"` // bumps when the peer set changes
	Planned   map[string]*serverlist.Location `json:"planned"`
	// ListSerial increases with every signed list (clients refuse a lower
	// one). Revocations are root-signed lists uploaded by an operator, by
	// root ID; the control plane cannot create or alter them.
	ListSerial  uint64                           `json:"listSerial"`
	Revocations map[string]serverlist.SignedBlob `json:"revocations,omitempty"`
}

type Store struct {
	mu   sync.Mutex
	path string
	d    data
}

func OpenStore(path string) (*Store, error) {
	s := &Store{path: path, d: data{NextIndex: 2, Accounts: map[string]*Account{}, Devices: map[string]*Device{}, Nodes: map[string]*Node{}, Admins: map[string]*Admin{}, Planned: map[string]*serverlist.Location{}}}
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return s, s.save()
	}
	if err != nil {
		return nil, err
	}
	if err := json.Unmarshal(b, &s.d); err != nil {
		return nil, fmt.Errorf("store: %w", err)
	}
	if err := s.verifyAudit(); err != nil {
		return nil, err
	}
	if s.d.Planned == nil {
		s.d.Planned = map[string]*serverlist.Location{}
	}
	return s, nil
}

func (s *Store) save() error {
	b, err := json.MarshalIndent(&s.d, "", " ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	}
	f.Close()
	if err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

func today() string { return time.Now().UTC().Format("2006-01-02") }

// ---- tunnel address plan ----

var (
	v4Base = netip.MustParseAddr("10.64.0.0")   // 10.64.0.0/10, .1 is each node's resolver
	v6Base = netip.MustParseAddr("fd68:616c::") // fd68:616c::/64 ("hal")
)

func addrsFor(index uint32) (netip.Prefix, netip.Prefix) {
	b4 := v4Base.As4()
	n := binary.BigEndian.Uint32(b4[:]) + index
	binary.BigEndian.PutUint32(b4[:], n)
	b6 := v6Base.As16()
	binary.BigEndian.PutUint32(b6[12:], index)
	return netip.PrefixFrom(netip.AddrFrom4(b4), 32), netip.PrefixFrom(netip.AddrFrom16(b6), 128)
}

const maxIndex = 0x3FFF00 - 1 // /10, minus 10.127.255.0/24 reserved for resolvers

// ---- audit ----

func (s *Store) auditLocked(actor, action, target string) {
	prev := ""
	if n := len(s.d.Audit); n > 0 {
		prev = s.d.Audit[n-1].Hash
	}
	e := AuditEntry{Time: time.Now().UTC().Truncate(time.Second), Actor: actor, Action: action, Target: target, Prev: prev}
	e.Hash = auditHash(e)
	s.d.Audit = append(s.d.Audit, e)
}

func auditHash(e AuditEntry) string {
	h := sha256.New()
	fmt.Fprintf(h, "%s|%s|%s|%s|%s", e.Time.Format(time.RFC3339), e.Actor, e.Action, e.Target, e.Prev)
	return hex.EncodeToString(h.Sum(nil))
}

// verifyAudit refuses to start if the audit chain was edited.
func (s *Store) verifyAudit() error {
	prev := ""
	for i, e := range s.d.Audit {
		if e.Prev != prev || auditHash(e) != e.Hash {
			return fmt.Errorf("audit log integrity check failed at entry %d", i)
		}
		prev = e.Hash
	}
	return nil
}

func hashToken(pepper []byte, token string) string {
	m := hmac.New(sha256.New, pepper)
	m.Write([]byte(token))
	return hex.EncodeToString(m.Sum(nil))
}
