package control

import (
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

func esc(k string) string { return strings.ReplaceAll(k, "/", "%2F") }

func (e *env) feed() map[string]PeerEntry {
	rec := httptest.NewRecorder()
	e.st.mu.Lock()
	e.s.nodePeers(rec, httptest.NewRequest("GET", "/v1/node/peers?nonce=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", nil), &Node{Enabled: true})
	e.st.mu.Unlock()
	var lr LeaseResponse
	if err := json.Unmarshal(rec.Body.Bytes(), &lr); err != nil || lr.Feed == nil {
		e.t.Fatalf("feed: %v", err)
	}
	f := *lr.Feed
	out := map[string]PeerEntry{}
	for _, p := range f.Peers {
		out[p.PublicKey] = p
	}
	return out
}

// Key rotation gives the device a new key and new addresses, removes the
// old key and addresses from what nodes receive, never hands an address
// out twice, and survives a failed store write.
func TestRotationNewAddress(t *testing.T) {
	e := setup(t)
	e.s.cfg.MaxAllocsPerDay = 1000 // the daily budget is not what this tests
	var acct map[string]string
	e.do("POST", "/v1/accounts", "", nil, &acct)
	auth := "Account " + acct["account"]
	k1, other := key(), key()
	var d1, dOther deviceView
	e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": k1}, &d1)
	e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": other}, &dOther)

	seen := map[string]bool{d1.IPv4: true, d1.IPv6: true, dOther.IPv4: true, dOther.IPv6: true}
	cur, curView := k1, d1
	for i := 0; i < 20; i++ {
		e.srvLimiterReset() // the per-address limit is not what this tests
		nk := key()
		var v deviceView
		if c := e.do("PUT", "/v1/devices/"+esc(cur), auth, map[string]string{"publicKey": nk}, &v); c != 200 {
			t.Fatalf("rotation %d: %d", i, c)
		}
		f := e.feed()
		// 1. new key accepted, 2. new address allocated
		if p, ok := f[nk]; !ok || p.IPv4 != v.IPv4 || p.IPv6 != v.IPv6 {
			t.Fatalf("rotation %d: new key not in the node feed: %+v", i, p)
		}
		if seen[v.IPv4] || seen[v.IPv6] {
			t.Fatalf("rotation %d: address reused: %+v", i, v)
		}
		seen[v.IPv4], seen[v.IPv6] = true, true
		// 3. old key revoked, 4. old address removed
		if _, ok := f[cur]; ok {
			t.Fatalf("rotation %d: old key still in the node feed", i)
		}
		for _, p := range f {
			if p.IPv4 == curView.IPv4 || p.IPv6 == curView.IPv6 {
				t.Fatalf("rotation %d: old address still assigned to %s", i, p.PublicKey)
			}
		}
		// 5. a client still using the old config is refused
		if c := e.do("PUT", "/v1/devices/"+esc(cur), auth, map[string]string{"publicKey": key()}, nil); c != 404 {
			t.Fatalf("rotation %d: old key still usable: %d", i, c)
		}
		cur, curView = nk, v
	}
	// 7. no duplicate addresses among all peers
	f := e.feed()
	addrs := map[string]string{}
	for k, p := range f {
		for _, a := range []string{p.IPv4, p.IPv6} {
			if o, dup := addrs[a]; dup {
				t.Fatalf("%s assigned to %s and %s", a, o, k)
			}
			addrs[a] = k
		}
	}
	// Deleting a device does not free its index for someone else.
	e.srvLimiterReset()
	e.do("DELETE", "/v1/devices/"+esc(other), auth, nil, nil)
	var nv deviceView
	e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": key()}, &nv)
	if seen[nv.IPv4] {
		t.Fatalf("a removed device's address was handed out again: %s", nv.IPv4)
	}

	// 6. interrupted rotation: the store write fails. The device keeps its
	// old key and address, on disk and in memory, and rotation can be
	// retried.
	e.srvLimiterReset()
	good := e.st.path
	e.st.path = "/nonexistent-dir/store.json"
	k2 := key()
	if c := e.do("PUT", "/v1/devices/"+esc(cur), auth, map[string]string{"publicKey": k2}, nil); c != 500 {
		t.Fatalf("failed write not reported: %d", c)
	}
	e.st.path = good
	f = e.feed()
	if _, ok := f[k2]; ok {
		t.Fatal("new key active although the write failed")
	}
	if p, ok := f[cur]; !ok || p.IPv4 != curView.IPv4 {
		t.Fatal("old key lost although the write failed")
	}
	reloaded, err := OpenStore(good)
	if err != nil {
		t.Fatal(err)
	}
	if _, ok := reloaded.d.Devices[k2]; ok {
		t.Fatal("new key on disk although the write failed")
	}
	e.srvLimiterReset()
	if c := e.do("PUT", "/v1/devices/"+esc(cur), auth, map[string]string{"publicKey": k2}, nil); c != 200 {
		t.Fatalf("retry after a failed write: %d", c)
	}
}

// Adds and rotations take addresses that are never reused, so each account
// gets a daily budget of them; it survives a restart and does not touch
// other accounts (red team A-3).
func TestAllocationBudgetPerAccount(t *testing.T) {
	e := setup(t)
	acct, other := e.newAccount(), e.newAccount()
	cur := key()
	if c := e.addDevice(acct, cur); c != 201 {
		t.Fatalf("add: %d", c)
	}
	rotate := func(auth string) int {
		e.srvLimiterReset() // the per-address limit is not what this tests
		nk := key()
		c := e.do("PUT", "/v1/devices/"+esc(cur), auth, map[string]string{"publicKey": nk}, nil)
		if c == 200 {
			cur = nk
		}
		return c
	}
	for i := 1; i < 8; i++ { // the add above was the first of 8
		if c := rotate(acct); c != 200 {
			t.Fatalf("rotation %d: %d", i, c)
		}
	}
	if c := rotate(acct); c != 429 {
		t.Fatalf("9th allocation today: %d, want 429", c)
	}
	e.srvLimiterReset()
	if c := e.addDevice(acct, key()); c != 429 {
		t.Fatalf("add past the budget: %d, want 429", c)
	}
	// A restart does not reset the budget.
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatal(err)
	}
	e.reopen(st)
	if c := rotate(acct); c != 429 {
		t.Fatalf("after restart: %d, want 429", c)
	}
	// Another account is unaffected.
	e.srvLimiterReset()
	if c := e.addDevice(other, key()); c != 201 {
		t.Fatalf("other account: %d", c)
	}
	// A new day starts a new budget.
	e.st.d.AllocDay = "2000-01-01"
	if c := rotate(acct); c != 200 {
		t.Fatalf("next day: %d", c)
	}
}

// A client that sends its body slowly must not hold the store lock.
func TestSlowAccountRequestDoesNotBlock(t *testing.T) {
	e := setup(t)
	var acct map[string]string
	e.do("POST", "/v1/accounts", "", nil, &acct)
	conn, err := net.Dial("tcp", strings.TrimPrefix(e.srv.URL, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.Write([]byte("POST /v1/devices HTTP/1.1\r\nHost: x\r\nAuthorization: Account " + acct["account"] + "\r\nContent-Length: 100\r\n\r\n{"))
	time.Sleep(100 * time.Millisecond)
	var wg sync.WaitGroup
	wg.Add(1)
	done := make(chan int, 1)
	go func() {
		defer wg.Done()
		done <- e.do("GET", "/v1/devices", "Account "+acct["account"], nil, nil)
	}()
	select {
	case c := <-done:
		if c != http.StatusOK {
			t.Fatalf("devices: %d", c)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("a slow account request blocked the store")
	}
	wg.Wait()
}
