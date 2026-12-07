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
