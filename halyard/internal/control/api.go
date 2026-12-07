// Package control is the Halyard control plane: the server registry, device
// registration and the node peer feed. It is deliberately separate from the
// VPN servers that carry traffic: it never sees user traffic, and the VPN
// servers never see account identifiers.
package control

import (
	"bytes"
	"crypto/ed25519"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math/big"
	"mime"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"regexp"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

type Config struct {
	Pepper     []byte // HMAC key for account numbers and tokens (secret)
	SigningKey ed25519.PrivateKey
	// PeerLease is how long a node may serve a peer set without renewing
	// it (default 10 minutes, at most 1 hour). Shorter: a revoked device
	// or a cut-off node stops sooner. Longer: nodes ride out longer
	// control-plane outages before they drop every client.
	PeerLease        time.Duration
	OpenRegistration bool // allow POST /v1/accounts (test networks; payments come later)
	MaxDevices       int  // per account
	// MaxAllocsPerDay is how many new tunnel addresses (device adds plus
	// key rotations) one account may take per UTC day (default 8).
	MaxAllocsPerDay int
	ListTTL         time.Duration // how long a signed list stays valid
	NodeStaleAfter  time.Duration // a node with no heartbeat for this long is hidden
	DNSv4, DNSv6    string
	// RootKeys are the offline roots' public keys. When set, revocation
	// lists are verified before they are stored; without them the control
	// plane can only read a list's claimed root and number, and an
	// unverifiable upload could take the place of a genuine list.
	RootKeys []ed25519.PublicKey
	// AllowPrivateNodeAddresses accepts private and shared (CGNAT) node
	// addresses, for lab networks. Never loopback, link-local or multicast.
	AllowPrivateNodeAddresses bool
}

type Server struct {
	cfg       Config
	st        *Store
	limiter   *limiter
	logins    *limiter // admin TOTP attempts, per name
	nodes     *limiter // node requests, per node token
	now       func() time.Time
	addrMoved map[string]time.Time // node ID -> last accepted address change (memory only)
	mux       *http.ServeMux       // public: clients and nodes
	adminMux  *http.ServeMux       // private: administrators only, see Admin
	listMu    sync.Mutex
	cached    []byte
	cacheAt   time.Time
	listDirty atomic.Bool
	// serialSavedAt is when signedList last saved the list serial (under st.mu).
	serialSavedAt time.Time
}

func New(cfg Config, st *Store) *Server {
	if cfg.MaxDevices == 0 {
		cfg.MaxDevices = 5
	}
	if cfg.MaxAllocsPerDay == 0 {
		cfg.MaxAllocsPerDay = 8
	}
	if cfg.ListTTL == 0 {
		cfg.ListTTL = 6 * time.Hour
	}
	cfg.ListTTL = min(cfg.ListTTL, serverlist.MaxListLifetime) // clients refuse a longer one
	if cfg.NodeStaleAfter == 0 {
		cfg.NodeStaleAfter = 90 * time.Second
	}
	if cfg.DNSv4 == "" {
		cfg.DNSv4, cfg.DNSv6 = "10.64.0.1", "fd68:616c::1"
	}
	s := &Server{cfg: cfg, st: st, limiter: newLimiter(), logins: newLimiter(), nodes: newLimiter(), now: time.Now, addrMoved: map[string]time.Time{}, mux: http.NewServeMux(), adminMux: http.NewServeMux()}
	r := s.mux.HandleFunc
	a := s.adminMux.HandleFunc
	r("GET /v1/relays", s.limit(10, s.relays))
	r("POST /v1/accounts", s.limit(1, s.createAccount))
	r("GET /v1/devices", s.limit(5, s.account(s.listDevices)))
	r("POST /v1/devices", s.limit(2, s.account(s.addDevice)))
	r("PUT /v1/devices/{key}", s.limit(2, s.account(s.rotateDevice)))
	r("DELETE /v1/devices/{key}", s.limit(5, s.account(s.removeDevice)))
	r("GET /v1/node/peers", s.node(30, 10, s.nodePeers))
	r("POST /v1/node/heartbeat", s.node(12, 5, s.nodeHeartbeat))
	a("POST /v1/admin/session", s.adminLogin)
	a("GET /v1/admin/nodes", s.admin("auditor", s.adminListNodes))
	a("POST /v1/admin/nodes", s.admin("operator", s.adminAddNode))
	a("PATCH /v1/admin/nodes/{id}", s.admin("operator", s.adminPatchNode))
	a("POST /v1/admin/nodes/{id}/token", s.admin("owner", s.adminRotateNodeToken))
	a("DELETE /v1/admin/nodes/{id}", s.admin("owner", s.adminDeleteNode))
	a("POST /v1/admin/accounts", s.admin("operator", s.adminCreateAccount))
	a("POST /v1/admin/accounts/delete", s.admin("owner", s.adminDeleteAccount))
	a("POST /v1/admin/devices/revoke", s.admin("operator", s.adminRevokeDevice))
	a("PUT /v1/admin/planned/{id}", s.admin("operator", s.adminPutPlanned))
	a("PUT /v1/admin/revocations", s.admin("owner", s.adminPutRevocations))
	a("DELETE /v1/admin/planned/{id}", s.admin("operator", s.adminDeletePlanned))
	a("GET /v1/admin/audit", s.admin("auditor", s.adminAudit))
	r("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })
	a("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok")) })
	return s
}

// ServeHTTP is the public API: clients and nodes. Administrative endpoints
// do not exist on it; they are served only by Admin, which the server binds
// to a private address (loopback by default, reached over SSH).
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	serve(s.mux, w, r)
}

// Admin is the administrative API, for a private listener only.
//
// A web page in the admin's browser can send requests to a loopback
// address too. Two checks keep it out: on a loopback listener the Host
// header must name a loopback host (a DNS-rebinding page sends its own
// name), and a request with a body must declare it as JSON (a page can
// send text/plain or form bodies without a CORS preflight, but not JSON).
func (s *Server) Admin() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if la, ok := r.Context().Value(http.LocalAddrContextKey).(*net.TCPAddr); ok && la.IP.IsLoopback() && !loopbackHost(r.Host) {
			fail(w, http.StatusForbidden, "the admin API answers only to a loopback host name")
			return
		}
		if r.Method != http.MethodGet && r.Method != http.MethodHead && r.ContentLength != 0 {
			if mt, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || mt != "application/json" {
				fail(w, http.StatusUnsupportedMediaType, "Content-Type: application/json required")
				return
			}
		}
		serve(s.adminMux, w, r)
	})
}

// loopbackHost reports whether a Host header names this machine's loopback
// interface: localhost or a loopback IP, with or without a port.
func loopbackHost(host string) bool {
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	host = strings.TrimSuffix(strings.TrimPrefix(host, "["), "]")
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip, err := netip.ParseAddr(host)
	return err == nil && ip.Unmap().IsLoopback()
}

func serve(m *http.ServeMux, w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
	m.ServeHTTP(w, r)
}

// ---- helpers ----

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func fail(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

func readJSON(r *http.Request, v any) error {
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	return dec.Decode(v)
}

func randomToken() string {
	b := make([]byte, 32)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

func clientIP(r *http.Request) string {
	h, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return h
}

func (s *Server) limit(perMin float64, h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !s.limiter.allow(limitKey(clientIP(r))+" "+r.Pattern, perMin) {
			w.Header().Set("Retry-After", "60")
			fail(w, http.StatusTooManyRequests, "rate limited")
			return
		}
		h(w, r)
	}
}

// ---- relays ----

// invalidateList is lock-free: callers hold s.st.mu, which relays takes
// while holding listMu.
func (s *Server) invalidateList() { s.listDirty.Store(true) }

func (s *Server) relays(w http.ResponseWriter, r *http.Request) {
	s.listMu.Lock()
	defer s.listMu.Unlock()
	if s.listDirty.Swap(false) || s.cached == nil || time.Since(s.cacheAt) > 15*time.Second {
		env, err := s.signedList()
		if err != nil {
			log.Printf("sign list: %v", err)
			fail(w, 500, "internal error")
			return
		}
		s.cached, _ = json.Marshal(env)
		s.cacheAt = time.Now()
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(s.cached)
}

// publishedLoad is the load the public list shows for a node. The list is
// unauthenticated and changes every few seconds, so an exact figure would
// let anyone follow a server's use over time, and on a home connection the
// household's own use. It is rounded to the nearest 25%, and for home
// nodes always 0 (the field stays so clients still parse it).
func publishedLoad(sv serverlist.Server) int {
	if sv.Ownership == "home" {
		return 0
	}
	return (min(max(sv.Load, 0), 100) + 12) / 25 * 25
}

// signedList includes only nodes an operator enabled AND that sent a healthy
// heartbeat recently. A country appears in the app only while a real,
// reachable server there is reporting in.
func (s *Server) signedList() (*serverlist.Envelope, error) {
	s.st.mu.Lock()
	now := time.Now()
	// The serial is never lower than the current Unix time in ms, so a store
	// restored from an old backup (or a lost write) still produces serials
	// above any a client has seen, instead of lists every client refuses
	// as a replay. It still increases by one when lists are made faster
	// than once a millisecond or the clock went back.
	//
	// While it equals the clock, a restart (with a later clock) yields
	// higher serials without it being saved, so it is not written for
	// every list (that would keep a record of when lists were last
	// fetched, to the millisecond). It is saved with any other change to
	// the store; on its own when it runs ahead of the clock (lists faster
	// than once a millisecond, or the clock went back), since a restart
	// could not recover that; and otherwise at most once an hour. The
	// first list after start is always saved.
	nowMs := uint64(max(now.UnixMilli(), 0)) // #nosec G115 -- clamped to >= 0
	floor := nowMs
	if s.serialSavedAt.IsZero() {
		// The last serial before a restart may have equalled the clock
		// without being saved; with a coarse clock (Windows) the restart
		// can read the same millisecond. Start one above it.
		floor++
	}
	s.st.d.ListSerial = max(s.st.d.ListSerial+1, floor)
	if s.st.d.ListSerial > nowMs || s.serialSavedAt.IsZero() || now.Sub(s.serialSavedAt) >= time.Hour {
		if err := s.st.save(); err != nil {
			s.st.mu.Unlock()
			return nil, fmt.Errorf("saving the list serial: %w", err)
		}
		s.serialSavedAt = now
	}
	l := &serverlist.List{Version: 1, Serial: s.st.d.ListSerial, GeneratedAt: now.UTC(), Expires: now.Add(s.cfg.ListTTL).UTC(), DNSv4: s.cfg.DNSv4, DNSv6: s.cfg.DNSv6}
	for _, n := range s.st.d.Nodes {
		switch {
		case n.Enabled && n.PublicKey != "" && now.Sub(n.LastHeartbeat) < s.cfg.NodeStaleAfter:
			sv := n.Server
			sv.Load = publishedLoad(sv)
			l.Servers = append(l.Servers, sv)
		case n.Enabled:
			// Registered but silent: shown as unavailable, without its
			// address or key, so nobody mistakes it for a working server.
			l.Unlisted = append(l.Unlisted, serverlist.Location{ID: n.ID, Country: n.Country, CountryName: n.CountryName,
				City: n.City, Status: "unavailable", Ownership: n.Ownership})
		}
	}
	for _, p := range s.st.d.Planned {
		l.Unlisted = append(l.Unlisted, *p)
	}
	for _, r := range s.st.d.Revocations {
		l.Revocations = append(l.Revocations, r)
	}
	s.st.mu.Unlock()
	slices.SortFunc(l.Revocations, func(a, b serverlist.SignedBlob) int { return strings.Compare(a.Data, b.Data) })
	slices.SortFunc(l.Servers, func(a, b serverlist.Server) int { return strings.Compare(a.ID, b.ID) })
	slices.SortFunc(l.Unlisted, func(a, b serverlist.Location) int { return strings.Compare(a.ID, b.ID) })
	return serverlist.Sign(l, s.cfg.SigningKey)
}

// ---- accounts & devices ----

func newAccountNumber() string {
	var b strings.Builder
	for i := 0; i < 16; i++ {
		n, _ := rand.Int(rand.Reader, big.NewInt(10))
		b.WriteByte(byte('0' + n.Int64())) // #nosec G115 -- n is in [0,10)
	}
	return b.String()
}

var accountRe = regexp.MustCompile(`^[0-9]{16}$`)

func (s *Server) createAccount(w http.ResponseWriter, r *http.Request) {
	if !s.cfg.OpenRegistration {
		fail(w, http.StatusForbidden, "registration is closed")
		return
	}
	num := newAccountNumber()
	s.st.mu.Lock()
	s.st.d.Accounts[hashToken(s.cfg.Pepper, "acct:"+num)] = &Account{Created: today()}
	err := s.st.save()
	s.st.mu.Unlock()
	if err != nil {
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{"account": num})
}

type accountHandler func(w http.ResponseWriter, r *http.Request, acct string, a *Account)

// account authenticates "Authorization: Account <16 digits>". The store lock
// is held for the whole handler so device changes are atomic. The request
// body is read in full before the lock is taken: a client that sends its
// body slowly must not hold the lock (and with it every other request and
// every node heartbeat) for the length of the read timeout.
func (s *Server) account(h accountHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		num, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Account ")
		if !ok || !accountRe.MatchString(num) {
			fail(w, http.StatusUnauthorized, "account number required")
			return
		}
		body, err := io.ReadAll(r.Body)
		if err != nil {
			fail(w, 400, "invalid request")
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		id := hashToken(s.cfg.Pepper, "acct:"+num)
		// The response is buffered too, so a client that reads slowly
		// cannot hold the lock either.
		rec := httptest.NewRecorder()
		s.st.mu.Lock()
		if a := s.st.d.Accounts[id]; a == nil {
			fail(rec, http.StatusUnauthorized, "unknown account")
		} else {
			h(rec, r, id, a)
		}
		s.st.mu.Unlock()
		for k, v := range rec.Header() {
			w.Header()[k] = v
		}
		w.WriteHeader(rec.Code)
		w.Write(rec.Body.Bytes())
	}
}

type deviceView struct {
	PublicKey string `json:"publicKey"`
	IPv4      string `json:"ipv4"`
	IPv6      string `json:"ipv6"`
	Created   string `json:"created"`
}

func (s *Server) view(key string, d *Device) deviceView {
	v4, v6 := addrsFor(d.Index)
	return deviceView{key, v4.String(), v6.String(), d.Created}
}

func (s *Server) listDevices(w http.ResponseWriter, r *http.Request, _ string, a *Account) {
	out := []deviceView{}
	for _, k := range a.Devices {
		out = append(out, s.view(k, s.st.d.Devices[k]))
	}
	writeJSON(w, 200, out)
}

func parseWGKey(s string) (string, bool) {
	k, err := wgtypes.ParseKey(s)
	if err != nil || k == (wgtypes.Key{}) {
		return "", false
	}
	return k.String(), true
}

func (s *Server) addDevice(w http.ResponseWriter, r *http.Request, id string, a *Account) {
	var req struct {
		PublicKey string `json:"publicKey"`
	}
	if err := readJSON(r, &req); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	key, ok := parseWGKey(req.PublicKey)
	if !ok {
		fail(w, 400, "invalid public key")
		return
	}
	if s.st.IsRevoked(key) {
		// A key removed or replaced once is never accepted again: whoever
		// took it (or a stale client) cannot put it back.
		fail(w, 409, "this key was revoked; generate a new one")
		return
	}
	if d, exists := s.st.d.Devices[key]; exists {
		if d.Account == id {
			writeJSON(w, 200, s.view(key, d))
		} else {
			fail(w, 409, "key already registered")
		}
		return
	}
	if len(a.Devices) >= s.cfg.MaxDevices {
		fail(w, 409, fmt.Sprintf("device limit (%d) reached; revoke a device first", s.cfg.MaxDevices))
		return
	}
	if s.st.d.NextIndex >= maxIndex {
		fail(w, 503, "address space exhausted")
		return
	}
	if !s.takeAllocLocked(w, id) {
		return
	}
	d := &Device{Account: id, Index: s.st.d.NextIndex, Created: today()}
	s.st.d.NextIndex++
	s.st.d.Devices[key] = d
	a.Devices = append(a.Devices, key)
	s.st.d.Revision++
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, 201, s.view(key, d))
}

// takeAllocLocked counts one new tunnel address against the account's daily
// budget, or answers 429 when it is used up. Every add and rotation takes
// an index that is never reused, so without it a client with many
// addresses could use up the whole plan. The count is saved with the
// device change it pays for; only today's counts are kept.
func (s *Server) takeAllocLocked(w http.ResponseWriter, acct string) bool {
	if d := today(); s.st.d.AllocDay != d || s.st.d.Allocs == nil {
		s.st.d.AllocDay, s.st.d.Allocs = d, map[string]int{}
	}
	if s.st.d.Allocs[acct] >= s.cfg.MaxAllocsPerDay {
		w.Header().Set("Retry-After", "3600")
		fail(w, http.StatusTooManyRequests, fmt.Sprintf("this account added or rotated %d devices today; try again tomorrow", s.cfg.MaxAllocsPerDay))
		return false
	}
	s.st.d.Allocs[acct]++
	return true
}

// rotateDevice swaps a device's key and gives it new tunnel addresses from
// a fresh index. Addresses are never reused: the index only grows. So an
// old key and the new one share neither key nor address, and a server that
// logs addresses cannot link traffic from before a rotation to traffic
// after it by address alone. (The operator's control plane still knows both
// belong to the same account: rotation is not anonymity.)
func (s *Server) rotateDevice(w http.ResponseWriter, r *http.Request, id string, a *Account) {
	old, ok := parseWGKey(r.PathValue("key"))
	if !ok {
		fail(w, 400, "invalid public key")
		return
	}
	var req struct {
		PublicKey string `json:"publicKey"`
	}
	if err := readJSON(r, &req); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	nk, ok := parseWGKey(req.PublicKey)
	if !ok {
		fail(w, 400, "invalid public key")
		return
	}
	d := s.st.d.Devices[old]
	if d == nil || d.Account != id {
		fail(w, 404, "no such device")
		return
	}
	if _, taken := s.st.d.Devices[nk]; taken {
		fail(w, 409, "key already registered")
		return
	}
	if s.st.IsRevoked(nk) {
		fail(w, 409, "this key was revoked; generate a new one")
		return
	}
	if s.st.d.NextIndex >= maxIndex {
		fail(w, 503, "address space exhausted")
		return
	}
	if !s.takeAllocLocked(w, id) {
		return
	}
	if err := s.st.revokeKeys(old); err != nil {
		s.st.d.Allocs[id]-- // nothing was allocated
		fail(w, 500, "internal error")
		return
	}
	// One store write replaces the old key and address with the new ones:
	// after a crash the store holds either the old device or the new one,
	// never both and never neither. Nodes drop the old peer (key and
	// address) at their next sync because it is no longer in the peer set.
	i := slices.Index(a.Devices, old)
	nd := &Device{Account: id, Index: s.st.d.NextIndex, Created: d.Created}
	s.st.d.NextIndex++
	delete(s.st.d.Devices, old)
	s.st.d.Devices[nk] = nd
	a.Devices[i] = nk
	s.st.d.Revision++
	if err := s.st.save(); err != nil {
		// Undo in memory so the API keeps matching what is on disk. The
		// index is not handed back: an index is never used twice.
		delete(s.st.d.Devices, nk)
		s.st.d.Devices[old] = d
		a.Devices[i] = old
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, 200, s.view(nk, nd))
}

func (s *Server) removeDevice(w http.ResponseWriter, r *http.Request, id string, a *Account) {
	key, ok := parseWGKey(r.PathValue("key"))
	d := s.st.d.Devices[key]
	if !ok || d == nil || d.Account != id {
		fail(w, 404, "no such device")
		return
	}
	if err := s.deleteDeviceLocked(key); err != nil {
		fail(w, 500, "internal error")
		return
	}
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	w.WriteHeader(204)
}

// deleteDeviceLocked records the key as revoked first; if that fails the
// device stays.
func (s *Server) deleteDeviceLocked(key string) error {
	if err := s.st.revokeKeys(key); err != nil {
		return err
	}
	s.dropDeviceLocked(key)
	return nil
}

func (s *Server) dropDeviceLocked(key string) {
	d := s.st.d.Devices[key]
	if a := s.st.d.Accounts[d.Account]; a != nil {
		a.Devices = slices.DeleteFunc(a.Devices, func(k string) bool { return k == key })
	}
	delete(s.st.d.Devices, key)
	s.st.d.Revision++
}

// ---- node feed ----

type nodeHandler func(w http.ResponseWriter, r *http.Request, n *Node)

// node authenticates a node token and limits each token to perMin requests
// a minute on the route (with the given burst), so one token cannot flood
// the store lock, the disk or the audit log.
func (s *Server) node(perMin, burst float64, h nodeHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tok, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok || tok == "" {
			fail(w, 401, "node token required")
			return
		}
		// Read the body and buffer the response outside the store lock: a
		// slow client holding a node token must not stall every other
		// request by trickling bytes while the lock is held.
		body, err := io.ReadAll(r.Body)
		if err != nil {
			fail(w, 400, "invalid request")
			return
		}
		r.Body = io.NopCloser(bytes.NewReader(body))
		th := hashToken(s.cfg.Pepper, "node:"+tok)
		rec := httptest.NewRecorder()
		s.st.mu.Lock()
		found := false
		for _, n := range s.st.d.Nodes {
			if subtle.ConstantTimeCompare([]byte(n.TokenHash), []byte(th)) == 1 {
				found = true
				if s.nodes.take(th+" "+r.Pattern, perMin, burst) {
					h(rec, r, n)
				} else {
					rec.Header().Set("Retry-After", "5")
					fail(rec, http.StatusTooManyRequests, "rate limited")
				}
				break
			}
		}
		s.st.mu.Unlock()
		if !found {
			fail(w, 401, "invalid node token")
			return
		}
		for k, v := range rec.Header() {
			w.Header()[k] = v
		}
		w.WriteHeader(rec.Code)
		w.Write(rec.Body.Bytes())
	}
}

type PeerEntry struct {
	PublicKey string `json:"publicKey"`
	IPv4      string `json:"ipv4"`
	IPv6      string `json:"ipv6"`
}

type PeerFeed struct {
	Revision uint64      `json:"revision"`
	Peers    []PeerEntry `json:"peers"`
	// Other nodes this node forwards multihop traffic to: port -> exit.
	Multihop []MultihopRoute `json:"multihop"`
}

type MultihopRoute struct {
	Port     int    `json:"port"`
	IPv4     string `json:"ipv4"`
	ExitPort int    `json:"exitPort"`
}

// LeaseResponse is the node peer feed: the peer set (omitted when the node
// already has this revision) and a signed lease for it.
type LeaseResponse struct {
	Feed  *PeerFeed             `json:"feed,omitempty"`
	Lease serverlist.SignedBlob `json:"lease"`
}

// FeedHash identifies a peer set and its multihop routes independently of
// order; the node computes it over what it applied and compares it with
// the lease.
func FeedHash(f *PeerFeed) string {
	peers := slices.Clone(f.Peers)
	slices.SortFunc(peers, func(a, b PeerEntry) int { return strings.Compare(a.PublicKey, b.PublicKey) })
	mh := slices.Clone(f.Multihop)
	slices.SortFunc(mh, func(a, b MultihopRoute) int { return a.Port - b.Port })
	b, _ := json.Marshal(struct {
		Peers    []PeerEntry     `json:"peers"`
		Multihop []MultihopRoute `json:"multihop"`
	}{peers, mh})
	h := sha256.Sum256(b)
	return base64.StdEncoding.EncodeToString(h[:])
}

var leaseNonce = regexp.MustCompile(`^[A-Za-z0-9_-]{22,86}$`)

// nodePeers gives every node the full device list (keys and tunnel
// addresses only) with a short signed lease. Nodes learn nothing about
// accounts. A node removes every peer when its lease runs out, so a node
// cut off from the control plane (outage, or an attacker blocking it to
// keep revoked devices connected) stops serving within one lease length.
func (s *Server) nodePeers(w http.ResponseWriter, r *http.Request, n *Node) {
	if !n.Enabled {
		// A disabled node serves nobody: its agent removes every peer when
		// it sees this, so an operator can cut a suspect node off at once.
		fail(w, 403, "node disabled")
		return
	}
	nonce := r.URL.Query().Get("nonce")
	if !leaseNonce.MatchString(nonce) {
		fail(w, 400, "nonce required")
		return
	}
	f := PeerFeed{Revision: s.st.d.Revision, Peers: make([]PeerEntry, 0, len(s.st.d.Devices))}
	for k, d := range s.st.d.Devices {
		v4, v6 := addrsFor(d.Index)
		f.Peers = append(f.Peers, PeerEntry{k, v4.String(), v6.String()})
	}
	for _, o := range s.st.d.Nodes {
		if o.ID != n.ID && o.Enabled && o.MultihopPort > 0 {
			f.Multihop = append(f.Multihop, MultihopRoute{Port: o.MultihopPort, IPv4: o.IPv4, ExitPort: o.Port})
		}
	}
	secs := int64(s.cfg.PeerLease / time.Second)
	if secs <= 0 {
		secs = 600
	}
	lease, err := serverlist.SignLease(serverlist.PeerLease{Nonce: nonce, Revision: f.Revision, PeersHash: FeedHash(&f),
		IssuedAt: time.Now().Unix(), Seconds: min(secs, serverlist.MaxLeaseSeconds)}, s.cfg.SigningKey)
	if err != nil {
		fail(w, 500, "internal error")
		return
	}
	out := LeaseResponse{Lease: *lease}
	if r.URL.Query().Get("since") != fmt.Sprint(f.Revision) {
		out.Feed = &f
	}
	writeJSON(w, 200, out)
}

type Heartbeat struct {
	PublicKey string `json:"publicKey"`
	Peers     int    `json:"peers"` // peers with a handshake in the last 3 minutes
	Load      int    `json:"load"`  // 0-100
	Healthy   bool   `json:"healthy"`
	// Current public addresses, only honoured for nodes an operator marked
	// as having a dynamic address (home connections).
	IPv4 string `json:"ipv4,omitempty"`
	IPv6 string `json:"ipv6,omitempty"`
}

const addressChangeInterval = 5 * time.Minute

func (s *Server) nodeHeartbeat(w http.ResponseWriter, r *http.Request, n *Node) {
	var hb Heartbeat
	if err := readJSON(r, &hb); err != nil || hb.Load < 0 || hb.Load > 100 || hb.Peers < 0 {
		fail(w, 400, "invalid heartbeat")
		return
	}
	key, ok := parseWGKey(hb.PublicKey)
	if !ok {
		fail(w, 400, "invalid public key")
		return
	}
	if key != n.PublicKey {
		if n.PublicKey == "" {
			s.st.auditLocked("node:"+n.ID, "node.key_enrolled", n.ID)
		} else {
			// A reinstalled node, or a stolen token used from another
			// machine. Either way clients must not be sent to the new key
			// until an operator has looked: the node is disabled and needs
			// a new certificate (which pins the key) and node-patch enabled.
			s.st.auditCollapsedLocked("node:"+n.ID, "node.key_changed_disabled", n.ID)
			n.Enabled = false
		}
		n.PublicKey = key
		s.invalidateList()
		s.st.save()
	}
	if n.DynamicAddress {
		v4, v6 := n.IPv4, n.IPv6
		if ip, err := netip.ParseAddr(hb.IPv4); err == nil && ip.Is4() && publicAddr(ip, s.cfg.AllowPrivateNodeAddresses) {
			v4 = hb.IPv4
		}
		if ip, err := netip.ParseAddr(hb.IPv6); err == nil && ip.Is6() && !ip.Is4In6() && publicAddr(ip, s.cfg.AllowPrivateNodeAddresses) {
			v6 = hb.IPv6
		}
		// At most one address change per node every 5 minutes: a home
		// connection gets a new address now and then, not every heartbeat.
		// Changes inside the window keep the old address, with no write and
		// no audit entry, so a flapping (or hostile) node cannot flood the
		// disk or the audit log.
		now := s.now()
		if (v4 != n.IPv4 || v6 != n.IPv6) && now.Sub(s.addrMoved[n.ID]) >= addressChangeInterval {
			s.addrMoved[n.ID] = now
			n.IPv4, n.IPv6 = v4, v6
			s.st.auditCollapsedLocked("node:"+n.ID, "node.address_changed", n.ID)
			s.invalidateList()
			s.st.save()
		}
	}
	n.Load, n.Peers = hb.Load, hb.Peers
	wasListed := time.Since(n.LastHeartbeat) < s.cfg.NodeStaleAfter
	if hb.Healthy {
		n.LastHeartbeat = time.Now()
	}
	if wasListed != hb.Healthy {
		s.invalidateList() // a node joined or left: don't serve a stale list
	}
	w.WriteHeader(204)
}

// ---- admin ----

var roles = map[string]int{"auditor": 1, "operator": 2, "owner": 3}

const sessionTTL = 15 * time.Minute

// credentialID names an admin's current token without revealing it.
func credentialID(a *Admin) string {
	h := sha256.Sum256([]byte("halyard-admin-credential-v1\n" + a.TokenHash))
	return base64.RawURLEncoding.EncodeToString(h[:12])
}

func (s *Server) sessionMAC(payload string) string {
	m := hmac.New(sha256.New, s.cfg.Pepper)
	m.Write([]byte("session:" + payload))
	return base64.RawURLEncoding.EncodeToString(m.Sum(nil))
}

// adminLogin needs the admin's token AND a current TOTP code, and returns a
// 15-minute session. Admin tokens are stored only as HMACs.
func (s *Server) adminLogin(w http.ResponseWriter, r *http.Request) {
	var req struct{ Name, Token, TOTP string }
	if err := readJSON(r, &req); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	// The answer is the same for unknown names, wrong secrets and a locked
	// name, so the endpoint does not reveal which admin names exist.
	s.st.mu.Lock()
	defer s.st.mu.Unlock()
	a := s.st.d.Admins[req.Name]
	tokenHash, secret := dummyAdminHash, ""
	if a != nil {
		tokenHash, secret = a.TokenHash, a.TOTPSecret
	}
	// The 256-bit token first, in constant time (against a dummy hash for
	// an unknown name). Only a wrong token is charged, to the sender's
	// address: every admin arrives from 127.0.0.1, so charging every
	// request there would let junk logins lock the real admins out (red
	// team H-7), and charging the name would do the same per name. Failures
	// are audited in memory and written with the next save, so a known name
	// costs no more time than an unknown one; past the limit they are not
	// audited, which bounds the memory a flood can use.
	if subtle.ConstantTimeCompare([]byte(tokenHash), []byte(hashToken(s.cfg.Pepper, "admin:"+req.Token))) != 1 || a == nil {
		if !s.limiter.allow(limitKey(clientIP(r))+" admin-login-failed", 1) {
			w.Header().Set("Retry-After", "60")
			fail(w, http.StatusTooManyRequests, "rate limited")
			return
		}
		if a != nil {
			s.st.auditLocked(req.Name, "admin.login_failed", "")
		}
		fail(w, 401, "invalid credentials")
		return
	}
	// The token is right; now the TOTP lockout: three wrong codes per name,
	// then one every 3 minutes (every admin arrives from 127.0.0.1 through
	// an SSH tunnel, so a per-address limit alone would not stop guessing).
	// The attempt is charged before the code is checked, so concurrent
	// attempts cannot all slip past the limit; a success is refunded.
	// TOTP only after the token matches: the replay guard records a used
	// code, and a guesser without the token must not be able to burn it.
	if !s.logins.allow("admin:"+req.Name, 1.0/3) {
		s.st.auditLocked(req.Name, "admin.login_locked", "")
		s.st.save()
		fail(w, 401, "invalid credentials")
		return
	}
	if secret == "" || !verifyTOTP(secret, req.TOTP, time.Now()) {
		s.st.auditLocked(req.Name, "admin.login_failed", "")
		s.st.save()
		fail(w, 401, "invalid credentials")
		return
	}
	s.logins.refund("admin:" + req.Name)
	exp := time.Now().Add(sessionTTL).Unix()
	payload := fmt.Sprintf("%s|%s|%d|%s", req.Name, a.Role, exp, credentialID(a))
	s.st.auditLocked(req.Name, "admin.login", "")
	s.st.save()
	writeJSON(w, 200, map[string]any{"session": base64.RawURLEncoding.EncodeToString([]byte(payload)) + "." + s.sessionMAC(payload), "expires": exp})
}

// dummyAdminHash stands in for an unknown admin so that both paths do the
// same work.
var dummyAdminHash = strings.Repeat("0", 64)

type adminHandler func(w http.ResponseWriter, r *http.Request, actor string)

func (s *Server) admin(minRole string, h adminHandler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		tok, _ := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		p64, mac, ok := strings.Cut(tok, ".")
		raw, err := base64.RawURLEncoding.DecodeString(p64)
		if !ok || err != nil || !hmac.Equal([]byte(mac), []byte(s.sessionMAC(string(raw)))) {
			fail(w, 401, "admin session required")
			return
		}
		parts := strings.Split(string(raw), "|")
		var exp int64
		if len(parts) != 4 || func() bool { _, err := fmt.Sscan(parts[2], &exp); return err != nil }() || time.Now().Unix() > exp {
			fail(w, 401, "session expired")
			return
		}
		s.st.mu.Lock()
		defer s.st.mu.Unlock()
		a := s.st.d.Admins[parts[0]]
		// Role comes from the store, not the token, so demotion is immediate.
		// The session is bound to the credential it was made with: removing
		// an admin and adding one with the same name (for example after the
		// old token leaked) ends every session of the old credential.
		if a == nil || !hmac.Equal([]byte(parts[3]), []byte(credentialID(a))) {
			fail(w, 401, "admin session required")
			return
		}
		if roles[a.Role] < roles[minRole] {
			fail(w, 403, "insufficient role")
			return
		}
		h(w, r, parts[0])
	}
}

func (s *Server) isOwnerLocked(name string) bool {
	a := s.st.d.Admins[name]
	return a != nil && a.Role == "owner"
}

func (s *Server) adminListNodes(w http.ResponseWriter, r *http.Request, _ string) {
	type nv struct {
		*Node
		TokenHash string `json:"tokenHash,omitempty"`
		Online    bool   `json:"online"`
	}
	out := []nv{}
	for _, n := range s.st.d.Nodes {
		out = append(out, nv{Node: n, Online: time.Since(n.LastHeartbeat) < s.cfg.NodeStaleAfter})
	}
	slices.SortFunc(out, func(a, b nv) int { return strings.Compare(a.ID, b.ID) })
	writeJSON(w, 200, out)
}

var nodeIDRe = regexp.MustCompile(`^[a-z]{2}-[a-z]{3}-[0-9]{3}$`)
var ccRe = regexp.MustCompile(`^[A-Z]{2}$`)

// nonPublic are ranges that IsGlobalUnicast accepts but that no client
// should be sent to: this network, shared address space (carrier-grade
// NAT), IETF protocol assignments, benchmarking, reserved, discard-only and
// local-use NAT64. Documentation ranges (192.0.2.0/24, 198.51.100.0/24,
// 203.0.113.0/24, 2001:db8::/32) are allowed: they route nowhere, and
// tests use them.
var nonPublic = []netip.Prefix{
	netip.MustParsePrefix("0.0.0.0/8"),
	netip.MustParsePrefix("100.64.0.0/10"),
	netip.MustParsePrefix("192.0.0.0/24"),
	netip.MustParsePrefix("198.18.0.0/15"),
	netip.MustParsePrefix("240.0.0.0/4"),
	netip.MustParsePrefix("100::/64"),
	netip.MustParsePrefix("64:ff9b:1::/48"),
}

// publicAddr reports whether clients may be sent to a node at ip: not
// loopback, link-local, multicast, unspecified, private or otherwise
// reserved. With allowPrivate (lab networks), private and shared ranges
// are accepted too, but never loopback, link-local, multicast or
// unspecified.
func publicAddr(ip netip.Addr, allowPrivate bool) bool {
	if ip.Zone() != "" || !ip.IsGlobalUnicast() {
		return false
	}
	if allowPrivate {
		return true
	}
	if ip.IsPrivate() {
		return false
	}
	for _, p := range nonPublic {
		if p.Contains(ip) {
			return false
		}
	}
	return true
}

func validateServer(sv *serverlist.Server, allowPrivate bool) error {
	if !nodeIDRe.MatchString(sv.ID) {
		return errors.New("id must look like lt-vno-001")
	}
	if !ccRe.MatchString(sv.Country) || !ccRe.MatchString(sv.PhysicalCountry) {
		return errors.New("country and physicalCountry must be ISO 3166 alpha-2")
	}
	if ip, err := netip.ParseAddr(sv.IPv4); err != nil || !ip.Is4() {
		return errors.New("invalid ipv4")
	} else if !publicAddr(ip, allowPrivate) {
		return errors.New("ipv4 must be a public address")
	}
	if sv.IPv6 != "" {
		if ip, err := netip.ParseAddr(sv.IPv6); err != nil || !ip.Is6() || ip.Is4In6() {
			return errors.New("invalid ipv6")
		} else if !publicAddr(ip, allowPrivate) {
			return errors.New("ipv6 must be a public address")
		}
	}
	if sv.Port < 1 || sv.Port > 65535 || sv.PingPort < 0 || sv.PingPort > 65535 || sv.MultihopPort < 0 || sv.MultihopPort > 65535 {
		return errors.New("invalid port")
	}
	if _, ok := serverlist.Hostings[sv.Ownership]; !ok {
		return errors.New("ownership must be one of home, owned, colocated, rented, free-tier, community")
	}
	if sv.City == "" || sv.CountryName == "" || sv.Provider == "" {
		return errors.New("city, countryName and provider are required")
	}
	if sv.PublicKey != "" {
		if _, ok := parseWGKey(sv.PublicKey); !ok {
			return errors.New("invalid publicKey")
		}
	}
	return nil
}

// portConflictLocked refuses a multihop port that another node already
// uses, or that equals a VPN or latency port of any node: every node
// listens on every other node's multihop port to forward to it, so two
// exits on one port would send one exit's multihop users to the other.
func (s *Server) portConflictLocked(sv *serverlist.Server) error {
	for _, o := range s.st.d.Nodes {
		if o.ID == sv.ID {
			continue
		}
		if sv.MultihopPort > 0 && (sv.MultihopPort == o.MultihopPort || sv.MultihopPort == o.Port || sv.MultihopPort == o.PingPort) {
			return fmt.Errorf("multihop port %d is already used by %s", sv.MultihopPort, o.ID)
		}
		if o.MultihopPort > 0 && (sv.Port == o.MultihopPort || sv.PingPort == o.MultihopPort) {
			return fmt.Errorf("port %d is %s's multihop port", o.MultihopPort, o.ID)
		}
	}
	if sv.MultihopPort > 0 && (sv.MultihopPort == sv.Port || sv.MultihopPort == sv.PingPort) {
		return fmt.Errorf("multihop port %d equals this node's own VPN or latency port", sv.MultihopPort)
	}
	return nil
}

func (s *Server) adminAddNode(w http.ResponseWriter, r *http.Request, actor string) {
	var sv serverlist.Server
	if err := readJSON(r, &sv); err != nil {
		fail(w, 400, "invalid request: "+err.Error())
		return
	}
	if sv.Protocols == nil {
		sv.Protocols = []string{"wireguard"}
	}
	if sv.Ownership == "" {
		sv.Ownership = "rented"
	}
	sv.Diskless = false // only set after verification, via PATCH
	if err := validateServer(&sv, s.cfg.AllowPrivateNodeAddresses); err != nil {
		fail(w, 400, err.Error())
		return
	}
	if _, exists := s.st.d.Nodes[sv.ID]; exists {
		fail(w, 409, "node exists")
		return
	}
	if err := s.portConflictLocked(&sv); err != nil {
		fail(w, 409, err.Error())
		return
	}
	tok := randomToken()
	// New nodes start disabled: an operator enables them after checking them.
	s.st.d.Nodes[sv.ID] = &Node{Server: sv, TokenHash: hashToken(s.cfg.Pepper, "node:"+tok)}
	s.st.auditLocked(actor, "node.add", sv.ID)
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, 201, map[string]string{"id": sv.ID, "nodeToken": tok})
}

func (s *Server) adminPatchNode(w http.ResponseWriter, r *http.Request, actor string) {
	defer s.invalidateList()
	n := s.st.d.Nodes[r.PathValue("id")]
	if n == nil {
		fail(w, 404, "no such node")
		return
	}
	body, err := io.ReadAll(r.Body)
	if err != nil {
		fail(w, 400, "invalid request")
		return
	}
	var patch struct {
		Enabled        *bool `json:"enabled"`
		DynamicAddress *bool `json:"dynamicAddress"`
	}
	if err := json.Unmarshal(body, &patch); err != nil {
		// {"enabled":"false"} must not answer 200 and leave the node on.
		fail(w, 400, "invalid request: enabled and dynamicAddress must be true or false")
		return
	}
	updated := n.Server
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(body, &fields); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	delete(fields, "enabled")
	delete(fields, "dynamicAddress")
	delete(fields, "id")
	if len(fields) > 0 {
		b, _ := json.Marshal(fields)
		if err := json.Unmarshal(b, &updated); err != nil {
			fail(w, 400, "invalid request")
			return
		}
		if _, ok := fields["cert"]; ok && updated.Cert != nil {
			// The certificate is signed offline; the control plane cannot
			// check the signature (it has no root key, private or public by
			// necessity), but it copies the certified claims so that list
			// and certificate agree, and refuses one for another node.
			c, err := serverlist.PeekCert(updated.Cert)
			if err != nil {
				fail(w, 400, "certificate: "+err.Error())
				return
			}
			if c.ID != n.ID || c.PublicKey != n.PublicKey {
				fail(w, 400, "certificate is for another node or key (the node reports "+n.PublicKey+")")
				return
			}
			c.ClaimsInto(&updated)
		}
		if err := s.portConflictLocked(&updated); err != nil {
			fail(w, 409, err.Error())
			return
		}
		if err := validateServer(&updated, s.cfg.AllowPrivateNodeAddresses); err != nil {
			fail(w, 400, err.Error())
			return
		}
	}
	// Sending clients to a machine is the owner's decision: enabling a
	// node, changing where it is (address, port, key) or letting it report
	// its own address. Operators keep routine work, including disabling.
	if !s.isOwnerLocked(actor) && ((patch.Enabled != nil && *patch.Enabled && !n.Enabled) ||
		(patch.DynamicAddress != nil && *patch.DynamicAddress && !n.DynamicAddress) ||
		updated.IPv4 != n.IPv4 || updated.IPv6 != n.IPv6 || updated.Port != n.Port || updated.PublicKey != n.PublicKey) {
		fail(w, 403, "only an owner can enable a node, change its address or key, or allow a dynamic address")
		return
	}
	if len(fields) > 0 {
		n.Server = updated
		s.st.auditLocked(actor, "node.update", n.ID)
	}
	if patch.DynamicAddress != nil {
		n.DynamicAddress = *patch.DynamicAddress
		s.st.auditLocked(actor, map[bool]string{true: "node.dynamic_address_on", false: "node.dynamic_address_off"}[n.DynamicAddress], n.ID)
	}
	if patch.Enabled != nil {
		n.Enabled = *patch.Enabled
		s.st.auditLocked(actor, map[bool]string{true: "node.enable", false: "node.disable"}[n.Enabled], n.ID)
	}
	s.st.d.Revision++
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, 200, n.Server)
}

func (s *Server) adminRotateNodeToken(w http.ResponseWriter, r *http.Request, actor string) {
	n := s.st.d.Nodes[r.PathValue("id")]
	if n == nil {
		fail(w, 404, "no such node")
		return
	}
	tok := randomToken()
	n.TokenHash = hashToken(s.cfg.Pepper, "node:"+tok)
	s.st.auditLocked(actor, "node.token_rotated", n.ID)
	s.st.save()
	writeJSON(w, 200, map[string]string{"nodeToken": tok})
}

func (s *Server) adminDeleteNode(w http.ResponseWriter, r *http.Request, actor string) {
	defer s.invalidateList()
	id := r.PathValue("id")
	if s.st.d.Nodes[id] == nil {
		fail(w, 404, "no such node")
		return
	}
	delete(s.st.d.Nodes, id)
	s.st.auditLocked(actor, "node.delete", id)
	s.st.d.Revision++
	s.st.save()
	w.WriteHeader(204)
}

// adminPutRevocations stores a root-signed revocation list for clients. With
// RootKeys configured it verifies the signature; it never changes a list. It
// keeps the newest per root, so an operator mistake cannot replace a newer
// list with an older one, except that a root's self-revocation always wins.
func (s *Server) adminPutRevocations(w http.ResponseWriter, r *http.Request, actor string) {
	defer s.invalidateList()
	var b serverlist.SignedBlob
	if err := readJSON(r, &b); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	var rl *serverlist.Revocations
	var err error
	if len(s.cfg.RootKeys) > 0 {
		rl, err = serverlist.ParseRevocations(&b, s.cfg.RootKeys)
	} else {
		rl, err = serverlist.PeekRevocations(&b)
	}
	if err != nil || rl.Root == "" {
		fail(w, 400, "not a revocation list signed by a configured root")
		return
	}
	// A self-revocation is always stored, but it locks the root's later
	// lists out only when its signature was verified: without -roots an
	// unsigned "root revoked" blob could otherwise lock a root out for good
	// (red team H-3).
	verified := len(s.cfg.RootKeys) > 0
	if old, ok := s.st.d.Revocations[rl.Root]; ok {
		prev, err := serverlist.PeekRevocations(&old)
		prevRevoked := false
		if verified {
			if p, perr := serverlist.ParseRevocations(&old, s.cfg.RootKeys); perr == nil {
				prevRevoked = p.RootRevoked
			}
		}
		switch {
		case prevRevoked && !rl.RootRevoked:
			fail(w, 409, "this root has revoked itself; no further list replaces that")
			return
		case rl.RootRevoked:
			// A root's self-revocation is always stored, whatever the
			// number of the list it replaces (which a stolen root key
			// could have set to the maximum).
		case err == nil && prev.Number >= rl.Number:
			fail(w, 409, "a revocation list with the same or a higher number is already stored")
			return
		}
	}
	if s.st.d.Revocations == nil {
		s.st.d.Revocations = map[string]serverlist.SignedBlob{}
	}
	s.st.d.Revocations[rl.Root] = b
	s.st.auditLocked(actor, "revocations.put", fmt.Sprintf("root %s number %d", rl.Root, rl.Number))
	s.st.save()
	w.WriteHeader(204)
}

// Planned locations are shown in the app as "planned", never as servers.
func (s *Server) adminPutPlanned(w http.ResponseWriter, r *http.Request, actor string) {
	defer s.invalidateList()
	var l serverlist.Location
	if err := readJSON(r, &l); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	l.ID, l.Status = r.PathValue("id"), "planned"
	if !nodeIDRe.MatchString(l.ID) || !ccRe.MatchString(l.Country) || l.CountryName == "" || len(l.Note) > 200 {
		fail(w, 400, "id like lt-vno-002, country (ISO alpha-2) and countryName required; note up to 200 characters")
		return
	}
	if _, ok := serverlist.Hostings[l.Ownership]; l.Ownership != "" && !ok {
		fail(w, 400, "unknown ownership")
		return
	}
	s.st.d.Planned[l.ID] = &l
	s.st.auditLocked(actor, "planned.put", l.ID)
	s.st.save()
	writeJSON(w, 200, l)
}

func (s *Server) adminDeletePlanned(w http.ResponseWriter, r *http.Request, actor string) {
	defer s.invalidateList()
	id := r.PathValue("id")
	if s.st.d.Planned[id] == nil {
		fail(w, 404, "no such planned location")
		return
	}
	delete(s.st.d.Planned, id)
	s.st.auditLocked(actor, "planned.delete", id)
	s.st.save()
	w.WriteHeader(204)
}

func (s *Server) adminRevokeDevice(w http.ResponseWriter, r *http.Request, actor string) {
	var req struct{ PublicKey string }
	if err := readJSON(r, &req); err != nil {
		fail(w, 400, "invalid request")
		return
	}
	key, ok := parseWGKey(req.PublicKey)
	if !ok || s.st.d.Devices[key] == nil {
		fail(w, 404, "no such device")
		return
	}
	if err := s.deleteDeviceLocked(key); err != nil {
		fail(w, 500, "internal error")
		return
	}
	s.st.auditLocked(actor, "device.revoke", key[:8]+"…")
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	w.WriteHeader(204)
}

// adminCreateAccount makes an account on a network with closed registration
// (a personal or invite-only network). The number is shown once; only its
// HMAC is stored, and the audit log records that an account was made, not
// which.
func (s *Server) adminCreateAccount(w http.ResponseWriter, r *http.Request, actor string) {
	num := newAccountNumber()
	s.st.d.Accounts[hashToken(s.cfg.Pepper, "acct:"+num)] = &Account{Created: today()}
	s.st.auditLocked(actor, "account.create", "")
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{"account": num})
}

// adminDeleteAccount removes an account and every device key on it. The
// number travels in the body, never in a URL that a proxy might log.
func (s *Server) adminDeleteAccount(w http.ResponseWriter, r *http.Request, actor string) {
	var req struct{ Account string }
	if err := readJSON(r, &req); err != nil || !accountRe.MatchString(req.Account) {
		fail(w, 400, "invalid request")
		return
	}
	id := hashToken(s.cfg.Pepper, "acct:"+req.Account)
	if s.st.d.Accounts[id] == nil {
		fail(w, 404, "no such account")
		return
	}
	var keys []string
	for key, d := range s.st.d.Devices {
		if d.Account == id {
			keys = append(keys, key)
		}
	}
	if err := s.st.revokeKeys(keys...); err != nil {
		fail(w, 500, "internal error")
		return
	}
	for _, key := range keys {
		s.dropDeviceLocked(key)
	}
	delete(s.st.d.Accounts, id)
	delete(s.st.d.Allocs, id)
	s.st.auditLocked(actor, "account.delete", fmt.Sprintf("%d devices", len(keys)))
	if err := s.st.save(); err != nil {
		fail(w, 500, "internal error")
		return
	}
	w.WriteHeader(204)
}

func (s *Server) adminAudit(w http.ResponseWriter, r *http.Request, _ string) {
	writeJSON(w, 200, s.st.d.Audit)
}

// ---- bootstrap ----

// AddAdmin creates an administrator and returns the token and TOTP secret.
// It is run from the server's command line, never over the API, so the first
// owner cannot be created remotely.
// RemoveAdmin deletes an administrator, from the server's command line only
// (stop the control plane first: the running server holds the store).
// Existing sessions of that admin end with the restart.
func (st *Store) RemoveAdmin(name string) error {
	st.mu.Lock()
	defer st.mu.Unlock()
	if _, ok := st.d.Admins[name]; !ok {
		return errors.New("no such admin")
	}
	delete(st.d.Admins, name)
	st.auditLocked("cli", "admin.remove", name)
	return st.save()
}

func (st *Store) AddAdmin(pepper []byte, name, role string) (token, totpSecret string, err error) {
	if _, ok := roles[role]; !ok {
		return "", "", errors.New("role must be owner, operator or auditor")
	}
	if !regexp.MustCompile(`^[a-z][a-z0-9_-]{2,31}$`).MatchString(name) {
		return "", "", errors.New("invalid admin name")
	}
	st.mu.Lock()
	defer st.mu.Unlock()
	if _, ok := st.d.Admins[name]; ok {
		return "", "", errors.New("admin exists")
	}
	token, totpSecret = randomToken(), newTOTPSecret()
	st.d.Admins[name] = &Admin{Role: role, TokenHash: hashToken(pepper, "admin:"+token), TOTPSecret: totpSecret}
	st.auditLocked("cli", "admin.add", name+":"+role)
	return token, totpSecret, st.save()
}
