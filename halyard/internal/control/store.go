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
	"slices"
	"strings"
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
	// Allocs counts the tunnel addresses (device adds and key rotations)
	// each account took on AllocDay, the current UTC date; the counts are
	// discarded when the date changes. Addresses are never reused, so
	// without a budget a client could use up the whole address plan.
	AllocDay string         `json:"allocDay,omitempty"`
	Allocs   map[string]int `json:"allocs,omitempty"`
}

type Store struct {
	mu   sync.Mutex
	path string
	d    data
	// revoked holds hashes of every device key ever removed or replaced.
	// It is kept in its own append-only file next to the store, written
	// before the store, so restoring store.json from an older backup (or
	// any rollback of it) cannot bring a revoked key back.
	revoked map[string]bool
	saves   int // successful writes of the store, for tests
}

func (s *Store) revokedPath() string { return s.path + ".revoked-keys" }

func keyHash(key string) string {
	h := sha256.Sum256([]byte("halyard-revoked-device-v1\n" + key))
	return hex.EncodeToString(h[:])
}

// IsRevoked reports whether a device key was removed or replaced before.
func (s *Store) IsRevoked(key string) bool { return s.revoked[keyHash(key)] }

// revokeKeys appends the keys to the revocation file and syncs it. Call it
// before the change is saved to the store: if it fails, change nothing.
func (s *Store) revokeKeys(keys ...string) error {
	f, err := os.OpenFile(s.revokedPath(), os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	var b []byte
	for _, k := range keys {
		b = append(b, keyHash(k)+"\n"...)
	}
	// A failed write (disk full) can leave part of a line; cut it off again
	// so the next append starts on a fresh line and the file stays readable.
	var size int64
	if st, serr := f.Stat(); serr == nil {
		size = st.Size()
	}
	if _, err = f.Write(b); err == nil {
		err = f.Sync()
	} else {
		f.Truncate(size)
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return fmt.Errorf("recording revoked device keys: %w", err)
	}
	for _, k := range keys {
		s.revoked[keyHash(k)] = true
	}
	return nil
}

// loadRevoked reads the revocation file and removes every revoked key the
// store still lists (after a restore from backup). A damaged line stops
// the control plane: guessing would either lose a revocation or invent one.
func (s *Store) loadRevoked() (removed int, err error) {
	s.revoked = map[string]bool{}
	b, err := os.ReadFile(s.revokedPath())
	if errors.Is(err, os.ErrNotExist) {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	// Every append ends with a newline and is acknowledged only after it
	// reached the disk, so text after the last newline is a write that was
	// cut short (crash, power loss) and never acknowledged: drop it, and
	// cut it from the file so later appends start on a fresh line.
	if i := strings.LastIndexByte(string(b), '\n'); i+1 != len(b) {
		b = b[:i+1]
		if err := os.Truncate(s.revokedPath(), int64(len(b))); err != nil {
			return 0, err
		}
	}
	for i, line := range strings.Split(strings.TrimSuffix(string(b), "\n"), "\n") {
		if len(b) == 0 {
			break
		}
		if len(line) != 64 || strings.Trim(line, "0123456789abcdef") != "" {
			return 0, fmt.Errorf("%s line %d is damaged; restore it (never from a backup older than the store) or repair it by hand", s.revokedPath(), i+1)
		}
		s.revoked[line] = true
	}
	for key, d := range s.d.Devices {
		if s.revoked[keyHash(key)] {
			if a := s.d.Accounts[d.Account]; a != nil {
				a.Devices = slices.DeleteFunc(a.Devices, func(k string) bool { return k == key })
			}
			delete(s.d.Devices, key)
			removed++
		}
	}
	if removed > 0 {
		s.d.Revision++
		s.auditLocked("control", "device.revoked_after_restore", fmt.Sprintf("%d devices", removed))
		return removed, s.save()
	}
	return 0, nil
}

func OpenStore(path string) (*Store, error) {
	s := &Store{path: path, d: data{NextIndex: 2, Accounts: map[string]*Account{}, Devices: map[string]*Device{}, Nodes: map[string]*Node{}, Admins: map[string]*Admin{}, Planned: map[string]*serverlist.Location{}}}
	b, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		// A missing store with a revocation file left is a lost store,
		// not a new one: loadRevoked keeps the revocations either way.
		if _, err := s.loadRevoked(); err != nil {
			return nil, err
		}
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
	if _, err := s.loadRevoked(); err != nil {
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
	if err := os.Rename(tmp, s.path); err != nil {
		return err
	}
	s.saves++
	return nil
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

// auditCollapsedLocked is auditLocked for events a node can repeat at will:
// the same event right after itself adds nothing and is not recorded again.
func (s *Store) auditCollapsedLocked(actor, action, target string) {
	if n := len(s.d.Audit); n > 0 {
		if l := s.d.Audit[n-1]; l.Actor == actor && l.Action == action && l.Target == target {
			return
		}
	}
	s.auditLocked(actor, action, target)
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
