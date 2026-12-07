package control

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// A node token used from a machine with another WireGuard key (stolen
// token, or a reinstall) must not redirect clients: the node is disabled
// until an operator re-enables it.
func TestHeartbeatKeyChangeDisablesNode(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "owner")
	var created map[string]string
	e.do("POST", "/v1/admin/nodes", op, map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Example"}, &created)
	auth := "Bearer " + created["nodeToken"]
	first := key()
	if c := e.do("POST", "/v1/node/heartbeat", auth, Heartbeat{PublicKey: first, Healthy: true}, nil); c != 204 {
		t.Fatalf("enrol: %d", c)
	}
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", op, map[string]any{"enabled": true}, nil)
	if !e.st.d.Nodes["lt-vno-001"].Enabled {
		t.Fatal("not enabled")
	}
	// Same key again: nothing changes.
	e.do("POST", "/v1/node/heartbeat", auth, Heartbeat{PublicKey: first, Healthy: true}, nil)
	if !e.st.d.Nodes["lt-vno-001"].Enabled {
		t.Fatal("disabled without a key change")
	}
	e.do("POST", "/v1/node/heartbeat", auth, Heartbeat{PublicKey: key(), Healthy: true}, nil)
	n := e.st.d.Nodes["lt-vno-001"]
	if n.Enabled {
		t.Fatal("node still enabled after its key changed")
	}
	if !e.s.listDirty.Load() {
		t.Fatal("cached list not invalidated")
	}
	found := false
	for _, a := range e.st.d.Audit {
		found = found || a.Action == "node.key_changed_disabled"
	}
	if !found {
		t.Fatal("key change not audited")
	}
	// A disabled node gets no peers (its agent then drops them all).
	if c := e.do("GET", "/v1/node/peers", auth, nil, nil); c != 403 {
		t.Fatalf("disabled node got peers: %d", c)
	}
}

// The store lock must not be held while a node's request body arrives.
func TestNodeRequestDoesNotHoldLockWhileReading(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "operator")
	var created map[string]string
	e.do("POST", "/v1/admin/nodes", op, map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Example"}, &created)

	conn, err := net.Dial("tcp", strings.TrimPrefix(e.srv.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	// Headers and a promise of 100 bytes, then nothing.
	conn.Write([]byte("POST /v1/node/heartbeat HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer " + created["nodeToken"] + "\r\nContent-Length: 100\r\n\r\n{"))
	time.Sleep(100 * time.Millisecond)

	var wg sync.WaitGroup
	wg.Add(1)
	done := make(chan int, 1)
	go func() {
		defer wg.Done()
		done <- e.do("GET", "/v1/relays", "", nil, nil)
	}()
	select {
	case c := <-done:
		if c != http.StatusOK {
			t.Fatalf("relays: %d", c)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("a slow node request blocked the store")
	}
	wg.Wait()
}

func TestAdminLoginLockoutPerName(t *testing.T) {
	e := setup(t)
	tok, secret, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), "root", "owner")
	if err != nil {
		t.Fatal(err)
	}
	try := func(name, token, code string) int {
		return e.do("POST", "/v1/admin/session", "", map[string]string{"Name": name, "Token": token, "TOTP": code}, nil)
	}
	wrongCode := func() string { return wrongTOTP(secret) }
	// The per-address limit (1/min, burst 3) would also stop this test, so
	// reset it between attempts: the point is the per-name limit, which
	// counts wrong codes sent with the right token.
	for i := 0; i < 3; i++ {
		e.srvLimiterReset()
		if c := try("root", tok, wrongCode()); c != 401 {
			t.Fatalf("attempt %d: %d", i, c)
		}
	}
	e.srvLimiterReset()
	if c := try("root", tok, TOTPCode(secret, time.Now())); c != 401 {
		t.Fatalf("locked name accepted the right token and code: %d", c)
	}
	// Unknown and locked names answer the same.
	e.srvLimiterReset()
	if c := try("nobody", "x", "000000"); c != 401 {
		t.Fatalf("unknown name: %d", c)
	}
}

func TestLimitKey(t *testing.T) {
	for in, want := range map[string]string{
		"203.0.113.9":                    "203.0.113.9",
		"::ffff:203.0.113.9":             "203.0.113.9",
		"2001:db8:1:2:aaaa::1":           "2001:db8:1:2::/64",
		"2001:db8:1:2:ffff:ffff:ffff:ff": "2001:db8:1:2::/64",
		"garbage":                        "garbage",
	} {
		if got := limitKey(in); got != want {
			t.Errorf("limitKey(%q) = %q, want %q", in, got, want)
		}
	}
}

func TestLimiterBounded(t *testing.T) {
	old := maxBuckets
	maxBuckets = 10
	defer func() { maxBuckets = old }()
	l := newLimiter()
	for i := 0; i < 10; i++ {
		if !l.allow(string(rune('a'+i)), 1) {
			t.Fatal("refused under the bound")
		}
	}
	// A full table evicts instead of refusing newcomers (red team A-4): a
	// flood of addresses must not lock every new client out.
	if !l.allow("new", 1) {
		t.Fatal("new client refused when the table was full")
	}
	if len(l.buckets) > 10 {
		t.Fatalf("table grew past its bound: %d buckets", len(l.buckets))
	}
	if !l.allow("a", 1) {
		t.Fatal("existing client refused")
	}
}

// Idle buckets are forgotten after ten minutes (or a full refill) even when
// the table is far from full, and the salt changes hourly (red team F-2).
func TestLimiterForgetsIdleClients(t *testing.T) {
	now := time.Unix(1_700_000_000, 0)
	l := newLimiter()
	l.now = func() time.Time { return now }
	ipA := limitKey("203.0.113.9") + " GET /v1/relays"
	l.allow(ipA, 10)
	kA := l.key(ipA)
	if l.buckets[kA] == nil {
		t.Fatal("no bucket for ipA")
	}
	now = now.Add(15 * time.Minute)
	l.allow(limitKey("198.51.100.1")+" GET /v1/relays", 10)
	if l.buckets[kA] != nil {
		t.Fatal("ipA's bucket kept after 15 idle minutes")
	}
	if len(l.buckets) != 1 {
		t.Fatalf("%d buckets", len(l.buckets))
	}
	salt := string(l.salt)
	now = now.Add(61 * time.Minute)
	l.allow("x", 10)
	if string(l.salt) == salt {
		t.Fatal("salt not replaced after an hour")
	}
}

// With a full table of active clients, a new address still gets a request
// through.
func TestLimiterFullTableAdmitsNewcomer(t *testing.T) {
	old := maxBuckets
	maxBuckets = 50
	defer func() { maxBuckets = old }()
	now := time.Unix(1_700_000_000, 0)
	l := newLimiter()
	l.now = func() time.Time { return now }
	for i := 0; i < 50; i++ {
		l.allow(fmt.Sprintf("10.0.0.%d", i), 1)
	}
	if !l.allow("192.0.2.77", 1) {
		t.Fatal("new client locked out by a full table")
	}
	if len(l.buckets) > 50 {
		t.Fatalf("%d buckets", len(l.buckets))
	}
}

func (e *env) srvLimiterReset() { e.s.limiter = newLimiter() }

// A node token flapping its reported address cannot flood the audit log or
// the disk: heartbeats are rate limited per token, and an address change is
// accepted at most once per node every 5 minutes (red team A-5).
func TestFlappingHeartbeatsBounded(t *testing.T) {
	e := setup(t)
	own := adminSession(t, e, "alice", "owner")
	var created map[string]string
	e.do("POST", "/v1/admin/nodes", own, map[string]any{"id": "lt-vno-001", "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "provider": "Home", "ownership": "home"}, &created)
	e.do("PATCH", "/v1/admin/nodes/lt-vno-001", own, map[string]any{"dynamicAddress": true}, nil)
	auth := "Bearer " + created["nodeToken"]
	nk := key()
	addrChanges := func() (n int) {
		for _, a := range e.st.d.Audit {
			if a.Action == "node.address_changed" {
				n++
			}
		}
		return n
	}
	saves := e.st.saves
	ok, limited := 0, 0
	for i := 0; i < 1000; i++ {
		switch e.do("POST", "/v1/node/heartbeat", auth, Heartbeat{PublicKey: nk, Healthy: true, IPv4: fmt.Sprintf("198.51.100.%d", 1+i%2)}, nil) {
		case 204:
			ok++
		case 429:
			limited++
		}
	}
	if ok > 6 || ok+limited != 1000 {
		t.Fatalf("%d heartbeats accepted, %d limited", ok, limited)
	}
	if n, s := addrChanges(), e.st.saves-saves; n > 1 || s > 3 {
		t.Fatalf("over HTTP: %d address-change audit entries, %d store writes", n, s)
	}

	// Past the per-token limit (one heartbeat a second for 1000 seconds),
	// changes still land at most once every 5 minutes, and repeated ones
	// collapse into one audit entry.
	now := time.Now()
	e.s.now = func() time.Time { return now }
	saves = e.st.saves
	e.st.mu.Lock()
	n := e.st.d.Nodes["lt-vno-001"]
	for i := 0; i < 1000; i++ {
		now = now.Add(time.Second)
		b, _ := json.Marshal(Heartbeat{PublicKey: nk, Healthy: true, IPv4: fmt.Sprintf("198.51.100.%d", 1+i%2)})
		e.s.nodeHeartbeat(httptest.NewRecorder(), httptest.NewRequest("POST", "/v1/node/heartbeat", bytes.NewReader(b)), n)
	}
	e.st.mu.Unlock()
	if s := e.st.saves - saves; s > 5 {
		t.Fatalf("%d store writes for 1000 flapping heartbeats", s)
	}
	if n := addrChanges(); n > 1 {
		t.Fatalf("%d address-change audit entries", n)
	}
}

// wrongTOTP is a six-digit code that none of the accepted steps produce.
func wrongTOTP(secret string) string {
	now := time.Now()
	valid := map[string]bool{}
	for _, d := range []time.Duration{-30 * time.Second, 0, 30 * time.Second} {
		valid[TOTPCode(secret, now.Add(d))] = true
	}
	for i := 0; ; i++ {
		if c := fmt.Sprintf("%06d", i); !valid[c] {
			return c
		}
	}
}

// Junk sent under a known admin name must not lock that admin out: a wrong
// token is charged to the sender's address, not to the name (red team A-6).
func TestAdminLoginWrongTokenDoesNotLockName(t *testing.T) {
	e := setup(t)
	tok, secret, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), "owner", "owner")
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < 5; i++ {
		e.srvLimiterReset()
		if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "owner", "Token": "junk", "TOTP": "123456"}, nil); c != 401 {
			t.Fatalf("junk attempt %d: %d", i, c)
		}
	}
	e.srvLimiterReset()
	if c := e.do("POST", "/v1/admin/session", "", map[string]string{"Name": "owner", "Token": tok, "TOTP": TOTPCode(secret, time.Now())}, nil); c != 200 {
		t.Fatalf("owner locked out by junk attempts: %d", c)
	}
}

// Concurrent logins with the right token and wrong codes cannot get more
// than the three allowed code checks between them (red team A-7).
func TestAdminLoginConcurrentAttemptsBounded(t *testing.T) {
	e := setup(t)
	tok, secret, err := e.st.AddAdmin([]byte("test-pepper-0123456789"), "root", "owner")
	if err != nil {
		t.Fatal(err)
	}
	body := fmt.Sprintf(`{"Name":"root","Token":%q,"TOTP":%q}`, tok, wrongTOTP(secret))
	var wg sync.WaitGroup
	// Hold the store so every attempt is in flight before any finishes.
	e.st.mu.Lock()
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			e.s.adminLogin(httptest.NewRecorder(), httptest.NewRequest("POST", "/v1/admin/session", strings.NewReader(body)))
		}()
	}
	time.Sleep(200 * time.Millisecond)
	e.st.mu.Unlock()
	wg.Wait()
	checks := 0
	for _, a := range e.st.d.Audit {
		if a.Action == "admin.login_failed" {
			checks++
		}
	}
	if checks > 3 {
		t.Fatalf("%d code checks for one name, want at most 3", checks)
	}
}

// A page in the admin's browser can POST text/plain to loopback without a
// preflight, or reach it under its own host name by DNS rebinding; the
// admin API refuses both (red team A-8).
func TestAdminRefusesCrossSiteRequests(t *testing.T) {
	e := setup(t)
	res, err := http.Post(e.adm.URL+"/v1/admin/session", "text/plain", strings.NewReader(`{"Name":"x","Token":"y","TOTP":"000000"}`))
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusUnsupportedMediaType {
		t.Fatalf("text/plain admin POST: %d", res.StatusCode)
	}
	req, _ := http.NewRequest("GET", e.adm.URL+"/v1/admin/nodes", nil)
	req.Host = "attacker.example:8444"
	res, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusForbidden {
		t.Fatalf("foreign Host header: %d", res.StatusCode)
	}
	for _, h := range []string{"localhost:8444", "127.0.0.1", "[::1]:8444"} {
		if !loopbackHost(h) {
			t.Errorf("loopbackHost(%q) = false", h)
		}
	}
}
