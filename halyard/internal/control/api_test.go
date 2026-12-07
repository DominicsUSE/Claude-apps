package control

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base32"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

type env struct {
	t    *testing.T
	srv  *httptest.Server
	adm  *httptest.Server
	st   *Store
	pub  ed25519.PublicKey
	path string
	s    *Server
}

func setup(t *testing.T) *env {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	path := filepath.Join(t.TempDir(), "store.json")
	st, err := OpenStore(path)
	if err != nil {
		t.Fatal(err)
	}
	s := New(Config{Pepper: []byte("test-pepper-0123456789"), SigningKey: priv, OpenRegistration: true, MaxDevices: 2}, st)
	srv := httptest.NewServer(s)
	adm := httptest.NewServer(s.Admin())
	t.Cleanup(srv.Close)
	t.Cleanup(adm.Close)
	return &env{t, srv, adm, st, pub, path, s}
}

func (e *env) do(method, path, auth string, body any, out any) int {
	var rd *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	} else {
		rd = bytes.NewReader(nil)
	}
	base := e.srv.URL
	if strings.HasPrefix(path, "/v1/admin/") {
		base = e.adm.URL
	}
	req, _ := http.NewRequest(method, base+path, rd)
	if auth != "" {
		req.Header.Set("Authorization", auth)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	// Distinct remote addresses are not possible with httptest; tests stay
	// under the rate limits instead.
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		e.t.Fatal(err)
	}
	defer res.Body.Close()
	if out != nil {
		json.NewDecoder(res.Body).Decode(out)
	}
	return res.StatusCode
}

func key() string { k, _ := wgtypes.GeneratePrivateKey(); return k.PublicKey().String() }

func TestTOTPVector(t *testing.T) {
	// RFC 6238 appendix B, SHA-1, T=59 -> 94287082 (last 6 digits: 287082)
	secret := base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString([]byte("12345678901234567890"))
	if got := TOTPCode(secret, time.Unix(59, 0)); got != "287082" {
		t.Fatalf("got %s", got)
	}
}

func TestTOTPReplayRejected(t *testing.T) {
	secret := newTOTPSecret()
	now := time.Now()
	code := TOTPCode(secret, now)
	if !verifyTOTP(secret, code, now) {
		t.Fatal("valid code rejected")
	}
	if verifyTOTP(secret, code, now) {
		t.Fatal("replayed code accepted")
	}
	if verifyTOTP(secret, TOTPCode(secret, now.Add(-5*time.Minute)), now) {
		t.Fatal("old code accepted")
	}
}

func TestDeviceLifecycle(t *testing.T) {
	e := setup(t)
	var acct map[string]string
	if c := e.do("POST", "/v1/accounts", "", nil, &acct); c != 201 {
		t.Fatalf("create account: %d", c)
	}
	auth := "Account " + acct["account"]
	if c := e.do("POST", "/v1/devices", "Account 0000000000000000", map[string]string{"publicKey": key()}, nil); c != 401 {
		t.Fatalf("unknown account accepted: %d", c)
	}
	k1, k2, k3 := key(), key(), key()
	var d1 deviceView
	if c := e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": k1}, &d1); c != 201 || d1.IPv4 != "10.64.0.2/32" {
		t.Fatalf("add device: %d %+v", c, d1)
	}
	if c := e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": "garbage"}, nil); c != 400 {
		t.Fatalf("garbage key: %d", c)
	}
	e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": k2}, nil)
	if c := e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": k3}, nil); c != 409 {
		t.Fatalf("device limit not enforced: %d", c)
	}
	var rot deviceView
	if c := e.do("PUT", "/v1/devices/"+strings.ReplaceAll(k1, "/", "%2F"), auth, map[string]string{"publicKey": k3}, &rot); c != 200 || rot.IPv4 == d1.IPv4 {
		t.Fatalf("rotate: %d %+v", c, rot)
	}
	if c := e.do("DELETE", "/v1/devices/"+strings.ReplaceAll(k3, "/", "%2F"), auth, nil, nil); c != 204 {
		t.Fatalf("delete: %d", c)
	}
	var list []deviceView
	e.do("GET", "/v1/devices", auth, nil, &list)
	if len(list) != 1 || list[0].PublicKey != k2 {
		t.Fatalf("list after delete: %+v", list)
	}
	raw, _ := os.ReadFile(e.path)
	if strings.Contains(string(raw), acct["account"]) {
		t.Fatal("account number stored in plaintext")
	}
}

func adminSession(t *testing.T, e *env, name, role string) string {
	tok, secret, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), name, role)
	if err != nil {
		t.Fatal(err)
	}
	var out map[string]any
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": name, "Token": "wrong", "TOTP": TOTPCode(secret, time.Now())}, nil); c != 401 {
		t.Fatalf("bad token accepted: %d", c)
	}
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": name, "Token": tok, "TOTP": "000000"}, nil); c != 401 {
		t.Fatalf("bad totp accepted: %d", c)
	}
	code := TOTPCode(secret, time.Now())
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": name, "Token": tok, "TOTP": code}, &out); c != 200 {
		t.Fatalf("login: %d", c)
	}
	return "Bearer " + out["session"].(string)
}

func TestNodesOnlyListedWhenEnabledAndHealthy(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "owner")
	node := map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Example Hosting UAB"}
	var created map[string]string
	if c := e.do("POST", "/v1/admin/nodes", op, node, &created); c != 201 {
		t.Fatalf("add node: %d", c)
	}
	relays := func() []serverlist.Server {
		var env serverlist.Envelope
		e.do("GET", "/v1/relays", "", nil, &env)
		l, err := serverlist.Verify(&env, []ed25519.PublicKey{e.pub}, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		return l.Servers
	}
	if n := len(relays()); n != 0 {
		t.Fatalf("disabled node listed")
	}
	nodeAuth := "Bearer " + created["nodeToken"]
	if c := e.do("POST", "/v1/node/heartbeat", "Bearer nope", Heartbeat{PublicKey: key(), Healthy: true}, nil); c != 401 {
		t.Fatalf("bad node token: %d", c)
	}
	nk := key()
	if c := e.do("POST", "/v1/node/heartbeat", nodeAuth, Heartbeat{PublicKey: nk, Healthy: true, Load: 40}, nil); c != 204 {
		t.Fatalf("heartbeat: %d", c)
	}
	if n := len(relays()); n != 0 {
		t.Fatalf("node listed before an operator enabled it")
	}
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", op, map[string]any{"enabled": true}, nil)
	// The relays cache lasts 15 s; check the signed list directly instead.
	s := New(Config{Pepper: []byte("test-pepper-0123456789"), SigningKey: ed25519.NewKeyFromSeed(make([]byte, 32))}, e.st)
	env1, _ := s.signedList()
	l, _ := serverlist.Verify(env1, []ed25519.PublicKey{ed25519.NewKeyFromSeed(make([]byte, 32)).Public().(ed25519.PublicKey)}, time.Now())
	if len(l.Servers) != 1 || l.Servers[0].PublicKey != nk || l.Servers[0].Load != 50 {
		t.Fatalf("enabled healthy node missing: %+v", l.Servers)
	}
	// Stale heartbeat hides it again.
	e.st.d.Nodes["lt-vno-001"].LastHeartbeat = time.Now().Add(-time.Hour)
	env2, _ := s.signedList()
	l, _ = serverlist.Verify(env2, []ed25519.PublicKey{ed25519.NewKeyFromSeed(make([]byte, 32)).Public().(ed25519.PublicKey)}, time.Now())
	if len(l.Servers) != 0 {
		t.Fatal("stale node still listed")
	}
	// Node feed contains device keys but nothing about accounts.
	var acct map[string]string
	e.do("POST", "/v1/accounts", "", nil, &acct)
	dk := key()
	e.do("POST", "/v1/devices", "Account "+acct["account"], map[string]string{"publicKey": dk}, nil)
	if c := e.do("GET", "/v1/node/peers", nodeAuth, nil, nil); c != 400 {
		t.Fatalf("peer feed without a nonce: %d", c)
	}
	nonce := "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
	var lr LeaseResponse
	e.do("GET", "/v1/node/peers?nonce="+nonce, nodeAuth, nil, &lr)
	if lr.Feed == nil || len(lr.Feed.Peers) != 1 || lr.Feed.Peers[0].PublicKey != dk {
		t.Fatalf("feed: %+v", lr.Feed)
	}
	lease, err := serverlist.OpenLease(&lr.Lease, []ed25519.PublicKey{e.pub})
	if err != nil || lease.Nonce != nonce || lease.Revision != lr.Feed.Revision || lease.PeersHash != FeedHash(lr.Feed) || lease.Seconds != 600 {
		t.Fatalf("lease: %+v %v", lease, err)
	}
	// Unchanged set: a renewed lease, no feed.
	var again LeaseResponse
	e.do("GET", fmt.Sprintf("/v1/node/peers?nonce=%s&since=%d", nonce, lr.Feed.Revision), nodeAuth, nil, &again)
	if again.Feed != nil {
		t.Fatal("unchanged feed sent again")
	}
	if l2, err := serverlist.OpenLease(&again.Lease, []ed25519.PublicKey{e.pub}); err != nil || l2.PeersHash != lease.PeersHash {
		t.Fatalf("renewal: %+v %v", l2, err)
	}
	// A lease is not a server list, or anything else signed with this key.
	if _, err := serverlist.ParseRevocations(&lr.Lease, []ed25519.PublicKey{e.pub}); err == nil {
		t.Fatal("lease accepted as another document type")
	}
	b, _ := json.Marshal(lr.Feed)
	if strings.Contains(string(b), "account") {
		t.Fatal("node feed leaks account data")
	}
}

func TestRBACAndAudit(t *testing.T) {
	e := setup(t)
	aud := adminSession(t, e, "audrey", "auditor")
	if c := e.do("POST", "/v1/admin/nodes", aud, map[string]any{"id": "de-fra-001"}, nil); c != 403 {
		t.Fatalf("auditor could add node: %d", c)
	}
	if c := e.do("GET", "/v1/admin/audit", aud, nil, nil); c != 200 {
		t.Fatalf("auditor cannot read audit: %d", c)
	}
	if c := e.do("GET", "/v1/admin/nodes", "Bearer forged.token", nil, nil); c != 401 {
		t.Fatalf("forged session: %d", c)
	}
	// Tamper with the audit log on disk: the store must refuse to open.
	raw, _ := os.ReadFile(e.path)
	os.WriteFile(e.path, []byte(strings.Replace(string(raw), "admin.login", "admin.logon", 1)), 0o600)
	if _, err := OpenStore(e.path); err == nil {
		t.Fatal("tampered audit log accepted")
	}
}

// Decisions that send clients somewhere or destroy data are the owner's;
// operators keep routine work (red team A-9).
func TestOwnerOnlyRoutes(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "operator")
	e.srvLimiterReset()
	own := adminSession(t, e, "alice", "owner")
	node := map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Example"}
	if c := e.do("POST", "/v1/admin/nodes", op, node, nil); c != 201 {
		t.Fatalf("operator add node: %d", c)
	}
	var acct map[string]string
	e.do("POST", "/v1/admin/accounts", op, nil, &acct)
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	now := time.Now()
	revs, _ := serverlist.SignRevocations(serverlist.Revocations{Number: 1, IssuedAt: now.Unix(), Expires: now.AddDate(0, 1, 0).Unix()}, priv)
	ownerOnly := []struct {
		method, path string
		body         any
		ok           int
	}{
		{"PATCH", "/v1/admin/nodes/lt-vno-001", map[string]any{"enabled": true}, 200},
		{"PATCH", "/v1/admin/nodes/lt-vno-001", map[string]any{"ipv4": "198.51.100.20"}, 200},
		{"PATCH", "/v1/admin/nodes/lt-vno-001", map[string]any{"port": 51900}, 200},
		{"PATCH", "/v1/admin/nodes/lt-vno-001", map[string]any{"publicKey": key()}, 200},
		{"PATCH", "/v1/admin/nodes/lt-vno-001", map[string]any{"dynamicAddress": true}, 200},
		{"POST", "/v1/admin/nodes/lt-vno-001/token", nil, 200},
		{"PUT", "/v1/admin/revocations", revs, 204},
		{"POST", "/v1/admin/accounts/delete", map[string]string{"Account": acct["account"]}, 204},
	}
	for _, r := range ownerOnly {
		if c := e.do(r.method, r.path, op, r.body, nil); c != 403 {
			t.Errorf("operator %s %s %v: %d, want 403", r.method, r.path, r.body, c)
		}
		if c := e.do(r.method, r.path, own, r.body, nil); c != r.ok {
			t.Errorf("owner %s %s %v: %d, want %d", r.method, r.path, r.body, c, r.ok)
		}
	}
	// A malformed flag is refused, not ignored (red team A-14).
	if c := e.do("PATCH", "/v1/admin/nodes/lt-vno-001", own, map[string]any{"enabled": "false"}, nil); c != 400 || !e.st.d.Nodes["lt-vno-001"].Enabled {
		t.Fatalf(`{"enabled":"false"}: %d, enabled %v`, c, e.st.d.Nodes["lt-vno-001"].Enabled)
	}
	// Routine work stays with operators.
	if c := e.do("PATCH", "/v1/admin/nodes/lt-vno-001", op, map[string]any{"enabled": false, "city": "Kaunas"}, nil); c != 200 {
		t.Fatalf("operator disable and rename: %d", c)
	}
	if c := e.do("GET", "/v1/admin/nodes", op, nil, nil); c != 200 {
		t.Fatalf("operator list: %d", c)
	}
	// Delete and re-add would hand out a new node token (red team H-8).
	if c := e.do("DELETE", "/v1/admin/nodes/lt-vno-001", op, nil, nil); c != 403 {
		t.Fatalf("operator delete node: %d", c)
	}
	if c := e.do("DELETE", "/v1/admin/nodes/lt-vno-001", own, nil, nil); c != 204 {
		t.Fatalf("owner delete node: %d", c)
	}
}

// Clients must never be sent to loopback, LAN or other non-public node
// addresses, whether an admin sets them or a dynamic node reports them
// (red team A-12).
func TestNodeAddressMustBePublic(t *testing.T) {
	base := serverlist.Server{ID: "lt-vno-001", Country: "LT", PhysicalCountry: "LT", CountryName: "Lithuania", City: "Vilnius",
		Port: 51820, Provider: "Example", Ownership: "rented"}
	for _, a := range []string{"127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.1", "169.254.1.1", "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "240.0.0.1", "::ffff:8.8.8.8"} {
		sv := base
		sv.IPv4 = a
		if err := validateServer(&sv, false); err == nil {
			t.Errorf("ipv4 %s accepted", a)
		}
	}
	for _, a := range []string{"::1", "fe80::1", "fd00::1", "ff02::1", "::", "::ffff:10.0.0.1"} {
		sv := base
		sv.IPv4, sv.IPv6 = "198.51.100.1", a
		if err := validateServer(&sv, false); err == nil {
			t.Errorf("ipv6 %s accepted", a)
		}
	}
	for _, a := range [][2]string{{"8.8.8.8", "2606:4700::1111"}, {"203.0.113.10", "2001:db8::1"}} {
		sv := base
		sv.IPv4, sv.IPv6 = a[0], a[1]
		if err := validateServer(&sv, false); err != nil {
			t.Errorf("%v refused: %v", a, err)
		}
	}
	// Lab networks may opt in to private addresses, never to loopback.
	sv := base
	sv.IPv4 = "172.30.2.2"
	if err := validateServer(&sv, true); err != nil {
		t.Errorf("private address refused in lab mode: %v", err)
	}
	sv.IPv4 = "127.0.0.1"
	if err := validateServer(&sv, true); err == nil {
		t.Error("loopback accepted in lab mode")
	}
	// A dynamic node cannot report a CGNAT or loopback address either.
	e := setup(t)
	own := adminSession(t, e, "alice", "owner")
	var created map[string]string
	node := map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Home", "ownership": "home"}
	if c := e.do("POST", "/v1/admin/nodes", own, node, &created); c != 201 {
		t.Fatalf("add: %d", c)
	}
	if c := e.do("POST", "/v1/admin/nodes", own, map[string]any{"id": "lt-vno-002", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "127.0.0.1", "port": 51820, "provider": "Home"}, nil); c != 400 {
		t.Fatalf("loopback node added: %d", c)
	}
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", own, map[string]any{"dynamicAddress": true}, nil)
	nk := key()
	for _, a := range []string{"100.64.1.1", "127.0.0.1"} {
		e.do("POST", "/v1/node/heartbeat", "Bearer "+created["nodeToken"], Heartbeat{PublicKey: nk, Healthy: true, IPv4: a}, nil)
		if got := e.st.d.Nodes["lt-vno-001"].IPv4; got != "203.0.113.10" {
			t.Fatalf("heartbeat moved the node to %s", got)
		}
	}
}

func TestUnlistedPlannedAndDynamicAddress(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "owner")
	node := map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Home connection", "ownership": "home"}
	var created map[string]string
	if c := e.do("POST", "/v1/admin/nodes", op, node, &created); c != 201 {
		t.Fatalf("add node: %d", c)
	}
	bad := map[string]any{"id": "de-fra-001", "country": "DE", "physicalCountry": "DE", "countryName": "Germany", "city": "Frankfurt", "ipv4": "203.0.113.11", "port": 51820, "provider": "X", "ownership": "free-ish"}
	if c := e.do("POST", "/v1/admin/nodes", op, bad, nil); c != 400 {
		t.Fatalf("unknown ownership accepted: %d", c)
	}
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", op, map[string]any{"enabled": true}, nil)
	if c := e.do("PUT", "/v1/admin/planned/de-fra-001", op, map[string]any{"country": "DE", "countryName": "Germany", "city": "Frankfurt", "note": "looking for a volunteer host"}, nil); c != 200 {
		t.Fatalf("put planned: %d", c)
	}
	list := func() *serverlist.List {
		s := New(Config{Pepper: []byte("test-pepper-0123456789"), SigningKey: ed25519.NewKeyFromSeed(make([]byte, 32))}, e.st)
		env, _ := s.signedList()
		l, err := serverlist.Verify(env, []ed25519.PublicKey{ed25519.NewKeyFromSeed(make([]byte, 32)).Public().(ed25519.PublicKey)}, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		return l
	}
	// Enabled but silent: unavailable, with no address or key in the list.
	l := list()
	if len(l.Servers) != 0 || len(l.Unlisted) != 2 {
		t.Fatalf("list: %+v", l)
	}
	for _, u := range l.Unlisted {
		if (u.ID == "lt-vno-001" && u.Status != "unavailable") || (u.ID == "de-fra-001" && u.Status != "planned") {
			t.Fatalf("status: %+v", u)
		}
	}
	b, _ := json.Marshal(l.Unlisted)
	if strings.Contains(string(b), "203.0.113.10") {
		t.Fatal("unavailable entry leaks the server address")
	}
	// Address reports are ignored until an operator allows them.
	nodeAuth := "Bearer " + created["nodeToken"]
	hb := Heartbeat{PublicKey: key(), Healthy: true, IPv4: "198.51.100.7"}
	e.do("POST", "/v1/node/heartbeat", nodeAuth, hb, nil)
	if e.st.d.Nodes["lt-vno-001"].IPv4 != "203.0.113.10" {
		t.Fatal("address changed without dynamicAddress")
	}
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", op, map[string]any{"dynamicAddress": true}, nil)
	e.do("POST", "/v1/node/heartbeat", nodeAuth, Heartbeat{PublicKey: hb.PublicKey, Healthy: true, IPv4: "10.0.0.5"}, nil)
	if e.st.d.Nodes["lt-vno-001"].IPv4 != "203.0.113.10" {
		t.Fatal("private address accepted")
	}
	e.do("POST", "/v1/node/heartbeat", nodeAuth, hb, nil)
	if e.st.d.Nodes["lt-vno-001"].IPv4 != "198.51.100.7" {
		t.Fatal("dynamic address not applied")
	}
	l = list()
	if len(l.Servers) != 1 || l.Servers[0].IPv4 != "198.51.100.7" || len(l.Unlisted) != 1 {
		t.Fatalf("after heartbeat: %+v", l)
	}
}

func TestAdminAccounts(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "owner")
	var acct map[string]string
	if c := e.do("POST", "/v1/admin/accounts", op, nil, &acct); c != 201 || len(acct["account"]) != 16 {
		t.Fatalf("create: %d %v", c, acct)
	}
	auth := "Account " + acct["account"]
	if c := e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": key()}, nil); c != 201 {
		t.Fatalf("new account cannot add a device: %d", c)
	}
	raw, _ := os.ReadFile(e.path)
	if strings.Contains(string(raw), acct["account"]) {
		t.Fatal("account number stored in plaintext")
	}
	if c := e.do("POST", "/v1/admin/accounts/delete", op, map[string]string{"Account": acct["account"]}, nil); c != 204 {
		t.Fatalf("delete: %d", c)
	}
	if c := e.do("GET", "/v1/devices", auth, nil, nil); c != 401 {
		t.Fatalf("deleted account still works: %d", c)
	}
	if c := e.do("POST", "/v1/admin/accounts/delete", op, map[string]string{"Account": acct["account"]}, nil); c != 404 {
		t.Fatalf("second delete: %d", c)
	}
	raw, _ = os.ReadFile(e.path)
	if strings.Contains(string(raw), `"devices":{"`) {
		t.Fatal("device of a deleted account kept")
	}
}

// Administrative endpoints must not exist on the public listener, and the
// client and node APIs must not exist on the private one.
func TestAdminOnlyOnPrivateListener(t *testing.T) {
	e := setup(t)
	for _, p := range []string{"/v1/admin/session", "/v1/admin/nodes", "/v1/admin/accounts", "/v1/admin/audit"} {
		res, err := http.Post(e.srv.URL+p, "application/json", strings.NewReader("{}"))
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != 404 && res.StatusCode != 405 {
			t.Fatalf("public %s: %d", p, res.StatusCode)
		}
	}
	for _, p := range []string{"/v1/relays", "/v1/node/peers", "/v1/devices"} {
		res, err := http.Get(e.adm.URL + p)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode != 404 {
			t.Fatalf("private %s: %d", p, res.StatusCode)
		}
	}
}

func TestRemoveAdmin(t *testing.T) {
	e := setup(t)
	if _, _, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), "mallory", "owner"); err != nil {
		t.Fatal(err)
	}
	if err := e.st.RemoveAdmin("mallory"); err != nil {
		t.Fatal(err)
	}
	if err := e.st.RemoveAdmin("mallory"); err == nil {
		t.Fatal("second removal succeeded")
	}
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "mallory", "Token": "x", "TOTP": "000000"}, nil); c != 401 {
		t.Fatalf("removed admin login: %d", c)
	}
}
