package control

import (
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func (e *env) newAccount() string {
	var acct map[string]string
	e.do("POST", "/v1/accounts", "", nil, &acct)
	return "Account " + acct["account"]
}

func (e *env) addDevice(auth, k string) int {
	return e.do("POST", "/v1/devices", auth, map[string]string{"publicKey": k}, nil)
}

// reopen serves the same configuration from another store.
func (e *env) reopen(st *Store) {
	e.st = st
	e.s = New(e.s.cfg, st)
	e.srv.Close()
	e.srv = httptest.NewServer(e.s)
	e.t.Cleanup(e.srv.Close)
}

func wgKey(*testing.T) string { return key() }
func urlKey(k string) string  { return esc(k) }

// Recovery scenarios on the control plane's registry (store.json).

// A device removed (stolen device) or replaced (key rotation) after a
// backup was taken stays revoked when that backup is restored, and its key
// can never be registered again.
func TestRestoredBackupDoesNotReviveRevokedDevices(t *testing.T) {
	e := setup(t)
	acct, other := e.newAccount(), e.newAccount()
	stolen, kept, rotated := wgKey(t), wgKey(t), wgKey(t)
	for _, d := range [][2]string{{acct, stolen}, {acct, rotated}, {other, kept}} {
		if c := e.addDevice(d[0], d[1]); c != 201 {
			t.Fatalf("add: %d", c)
		}
	}
	backup, err := os.ReadFile(e.path)
	if err != nil {
		t.Fatal(err)
	}
	if c := e.do("DELETE", "/v1/devices/"+urlKey(stolen), acct, nil, nil); c != 204 {
		t.Fatalf("remove stolen device: %d", c)
	}
	newKey := wgKey(t)
	if c := e.do("PUT", "/v1/devices/"+urlKey(rotated), acct, map[string]string{"publicKey": newKey}, nil); c != 200 {
		t.Fatalf("rotate: %d", c)
	}

	// The operator restores last week's backup.
	if err := os.WriteFile(e.path, backup, 0o600); err != nil {
		t.Fatal(err)
	}
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatal(err)
	}
	for _, k := range []string{stolen, rotated} {
		if st.d.Devices[k] != nil {
			t.Errorf("revoked key %s… is back after the restore", k[:8])
		}
	}
	if st.d.Devices[kept] == nil {
		t.Error("a device that was never revoked was lost")
	}
	if !strings.Contains(st.d.Audit[len(st.d.Audit)-1].Action, "revoked_after_restore") {
		t.Error("the restore cleanup is not in the audit log")
	}
	e.reopen(st)
	// Neither the thief nor a stale client can put the key back.
	for _, k := range []string{stolen, rotated} {
		if c := e.addDevice(acct, k); c != 409 {
			t.Errorf("revoked key registered again: %d", c)
		}
	}
	if c := e.do("PUT", "/v1/devices/"+urlKey(kept), other, map[string]string{"publicKey": stolen}, nil); c != 409 {
		t.Errorf("rotated onto a revoked key: %d", c)
	}
}

// A lost store (deleted, disk replaced) with the revocation file kept
// does not forget revocations either.
func TestLostStoreKeepsRevocations(t *testing.T) {
	e := setup(t)
	acct := e.newAccount()
	k := wgKey(t)
	e.addDevice(acct, k)
	e.do("DELETE", "/v1/devices/"+urlKey(k), acct, nil, nil)
	os.Remove(e.path)
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatal(err)
	}
	if !st.IsRevoked(k) {
		t.Fatal("revocation forgotten with the store")
	}
}

// A damaged registry or revocation file stops the control plane instead of
// starting with guessed data (nodes then stop serving when their leases
// run out; clients keep the last signed list).
func TestCorruptedRegistryRefused(t *testing.T) {
	e := setup(t)
	acct := e.newAccount()
	k := wgKey(t)
	e.addDevice(acct, k)
	e.do("DELETE", "/v1/devices/"+urlKey(k), acct, nil, nil)
	good, _ := os.ReadFile(e.path)

	os.WriteFile(e.path, good[:len(good)/2], 0o600)
	if _, err := OpenStore(e.path); err == nil {
		t.Error("truncated store accepted")
	}
	os.WriteFile(e.path, good, 0o600)
	rev, _ := os.ReadFile(e.path + ".revoked-keys")
	os.WriteFile(e.path+".revoked-keys", append(rev, []byte("not-a-hash\n")...), 0o600)
	if _, err := OpenStore(e.path); err == nil {
		t.Error("damaged revocation file accepted")
	}
	os.WriteFile(e.path+".revoked-keys", rev, 0o600)
	if _, err := OpenStore(e.path); err != nil {
		t.Fatalf("repaired files refused: %v", err)
	}
}

// A revocation that cannot be written to disk leaves the device in place
// and reports an error, rather than revoking in memory only.
func TestRevocationNotLostOnWriteFailure(t *testing.T) {
	e := setup(t)
	acct := e.newAccount()
	k := wgKey(t)
	e.addDevice(acct, k)
	os.Remove(e.path + ".revoked-keys")
	os.Mkdir(e.path+".revoked-keys", 0o700) // cannot be opened for writing
	if c := e.do("DELETE", "/v1/devices/"+urlKey(k), acct, nil, nil); c != 500 {
		t.Fatalf("delete with unwritable revocation file: %d", c)
	}
	if e.st.d.Devices[k] == nil {
		t.Fatal("device removed although its revocation was not recorded")
	}
}

// Compromised administrator: after removal their session no longer works, and what they did is in the (hash-chained) audit log for
// the other administrators to undo. Nodes they added carry no root
// certificate, so clients refuse them anyway (see e2e: "a server invented
// by the control plane ... is refused").
func TestCompromisedAdminRecovery(t *testing.T) {
	e := setup(t)
	mallory := adminSession(t, e, "mallory", "owner")
	node := map[string]any{"id": "us-nyc-009", "country": "US", "physicalCountry": "US", "countryName": "United States", "city": "New York", "ipv4": "198.51.100.9", "port": 51820, "provider": "Example"}
	if c := e.do("POST", "/v1/admin/nodes", mallory, node, nil); c != 201 {
		t.Fatalf("add node: %d", c)
	}
	if err := e.st.RemoveAdmin("mallory"); err != nil {
		t.Fatal(err)
	}
	// Removal takes effect at once, without a restart.
	if c := e.do("GET", "/v1/admin/nodes", mallory, nil, nil); c < 400 {
		t.Fatalf("removed admin's session still works: %d", c)
	}
	// Re-adding the name with a new credential does not revive the stolen
	// session (sessions are bound to the credential they were made with).
	e.srvLimiterReset()
	e.s.logins = newLimiter() // adminSession's deliberate wrong attempts lock the name
	newMallory := adminSession(t, e, "mallory", "owner")
	if c := e.do("GET", "/v1/admin/nodes", mallory, nil, nil); c != 401 {
		t.Fatalf("old session works again after the name was re-added: %d", c)
	}
	if c := e.do("GET", "/v1/admin/nodes", newMallory, nil, nil); c != 200 {
		t.Fatalf("new credential's session: %d", c)
	}
	e.srvLimiterReset()
	owner := adminSession(t, e, "alice", "owner")
	var audit []AuditEntry
	e.do("GET", "/v1/admin/audit", owner, nil, &audit)
	found := false
	for _, a := range audit {
		found = found || (a.Actor == "mallory" && a.Action == "node.add" && a.Target == "us-nyc-009")
	}
	if !found {
		t.Fatalf("the removed admin's action is not in the audit log: %+v", audit)
	}
	if c := e.do("DELETE", "/v1/admin/nodes/us-nyc-009", owner, nil, nil); c != 204 {
		t.Fatalf("undo: %d", c)
	}
}

// Every node forwards each other node's multihop port to that node, so a
// port may belong to one exit only.
func TestMultihopPortUnique(t *testing.T) {
	e := setup(t)
	op := adminSession(t, e, "ops", "operator")
	node := func(id string, mh int) map[string]any {
		return map[string]any{"id": id, "country": "LT", "physicalCountry": "LT", "countryName": "Lithuania", "city": "Vilnius", "ipv4": "203.0.113.10", "port": 51820, "pingPort": 51821, "multihopPort": mh, "provider": "Example"}
	}
	if c := e.do("POST", "/v1/admin/nodes", op, node("lt-vno-001", 52001), nil); c != 201 {
		t.Fatalf("first: %d", c)
	}
	for name, n := range map[string]map[string]any{
		"same multihop port":           node("lt-vno-002", 52001),
		"multihop on the VPN port":     node("lt-vno-003", 51820),
		"multihop on the latency port": node("lt-vno-004", 51821),
	} {
		if c := e.do("POST", "/v1/admin/nodes", op, n, nil); c != 409 {
			t.Errorf("%s: %d", name, c)
		}
	}
	if c := e.do("POST", "/v1/admin/nodes", op, node("lt-vno-005", 52002), nil); c != 201 {
		t.Fatalf("distinct port: %d", c)
	}
	if c := e.do("PATCH", "/v1/admin/nodes/lt-vno-005", op, map[string]any{"multihopPort": 52001}, nil); c != 409 {
		t.Errorf("patched onto a used port: %d", c)
	}
}

// A write cut short (crash or full disk mid-append) leaves part of a line
// at the end of the revocation file. That fragment was never acknowledged,
// so it is dropped at start, and the next revocation is still read back.
func TestRevocationFileTornAppend(t *testing.T) {
	e := setup(t)
	acct := e.newAccount()
	k1, k2 := wgKey(t), wgKey(t)
	e.addDevice(acct, k1)
	e.addDevice(acct, k2)
	e.do("DELETE", "/v1/devices/"+urlKey(k1), acct, nil, nil)
	rev := e.path + ".revoked-keys"
	f, _ := os.OpenFile(rev, os.O_WRONLY|os.O_APPEND, 0o600)
	f.WriteString("0123456789abcdef01234") // torn line, no newline
	f.Close()
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatalf("torn final line stopped the control plane: %v", err)
	}
	e.reopen(st)
	if !st.IsRevoked(k1) {
		t.Fatal("complete revocation lost")
	}
	if c := e.do("DELETE", "/v1/devices/"+urlKey(k2), acct, nil, nil); c != 204 {
		t.Fatalf("revoke after torn append: %d", c)
	}
	st, err = OpenStore(e.path)
	if err != nil {
		t.Fatalf("revocation file unreadable after the next append: %v", err)
	}
	if !st.IsRevoked(k1) || !st.IsRevoked(k2) {
		t.Fatal("revocation lost")
	}
	if b, _ := os.ReadFile(rev); strings.Count(string(b), "\n") != 2 || len(b) != 2*65 {
		t.Fatalf("revocation file not clean: %q", b)
	}
}
