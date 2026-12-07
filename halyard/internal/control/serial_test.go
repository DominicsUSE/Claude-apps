package control

import (
	"bytes"
	"crypto/ed25519"
	"encoding/json"
	"maps"
	"net/http/httptest"
	"os"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

func listOf(t *testing.T, s *Server, pub ed25519.PublicKey) *serverlist.List {
	t.Helper()
	env, err := s.signedList()
	if err != nil {
		t.Fatal(err)
	}
	l, err := serverlist.Verify(env, []ed25519.PublicKey{pub}, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	return l
}

// Restoring the store from an old backup must not make the control plane
// sign lists with serials clients have already seen (they would refuse
// every new list as a replay).
func TestListSerialSurvivesStoreRestore(t *testing.T) {
	e := setup(t)
	backup, err := os.ReadFile(e.path)
	if err != nil {
		t.Fatal(err)
	}
	var last uint64
	for range 5 {
		l := listOf(t, e.s, e.pub)
		if l.Serial <= last {
			t.Fatalf("serial %d after %d", l.Serial, last)
		}
		last = l.Serial
	}
	if last < uint64(time.Now().Add(-5*time.Second).UnixMilli()) {
		t.Fatalf("serial %d is not anchored to the clock", last)
	}
	if err := os.WriteFile(e.path, backup, 0o600); err != nil {
		t.Fatal(err)
	}
	time.Sleep(20 * time.Millisecond) // restores happen later than the backup
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatal(err)
	}
	s := New(e.s.cfg, st)
	if l := listOf(t, s, e.pub); l.Serial <= last {
		t.Fatalf("after restore serial %d, clients have seen %d", l.Serial, last)
	}
}

// A list whose serial could not be saved is not handed out.
func TestListNotSignedWhenSerialUnsaved(t *testing.T) {
	e := setup(t)
	e.st.path = "/nonexistent-dir/store.json"
	if _, err := e.s.signedList(); err == nil {
		t.Fatal("list signed although its serial was not saved")
	}
}

// Regenerating the list does not rewrite the store when nothing else
// changed, so store.json does not record when lists were fetched; serials
// still increase (red team F-9).
func TestListRegenerationDoesNotRewriteStore(t *testing.T) {
	e := setup(t)
	listOf(t, e.s, e.pub) // the first list after start saves its serial
	before, _ := os.ReadFile(e.path)
	saves := e.st.saves
	var last uint64
	for range 100 {
		time.Sleep(2 * time.Millisecond) // list requests, not a burst within one millisecond
		e.s.invalidateList()
		rec := httptest.NewRecorder()
		e.s.relays(rec, httptest.NewRequest("GET", "/v1/relays", nil))
		var env serverlist.Envelope
		if err := json.Unmarshal(rec.Body.Bytes(), &env); err != nil {
			t.Fatal(err)
		}
		l, err := serverlist.Verify(&env, []ed25519.PublicKey{e.pub}, time.Now())
		if err != nil {
			t.Fatal(err)
		}
		if l.Serial <= last {
			t.Fatalf("serial %d after %d", l.Serial, last)
		}
		last = l.Serial
	}
	after, _ := os.ReadFile(e.path)
	if e.st.saves != saves || !bytes.Equal(before, after) {
		t.Fatalf("store rewritten %d times by list regeneration alone", e.st.saves-saves)
	}
	// A restart (a store as last saved, a later clock) still continues
	// above every serial handed out, even right after a burst of lists
	// that ran the serial ahead of the clock.
	for range 50 {
		last = listOf(t, e.s, e.pub).Serial
	}
	st, err := OpenStore(e.path)
	if err != nil {
		t.Fatal(err)
	}
	if l := listOf(t, New(e.s.cfg, st), e.pub); l.Serial <= last {
		t.Fatalf("after restart serial %d, clients have seen %d", l.Serial, last)
	}
}

// The public list shows load only in 25% steps, and none for home nodes
// (red team F-3).
func TestPublishedLoadCoarse(t *testing.T) {
	e := setup(t)
	for id, n := range map[string]struct {
		ownership string
		load      int
	}{"lt-vno-001": {"rented", 37}, "lt-vno-002": {"rented", 63}, "lt-vno-003": {"home", 88}} {
		e.st.d.Nodes[id] = &Node{Server: serverlist.Server{ID: id, IPv4: "203.0.113.10", Port: 51820, PublicKey: key(), Ownership: n.ownership, Load: n.load},
			Enabled: true, LastHeartbeat: time.Now()}
	}
	got := map[string]int{}
	for _, sv := range listOf(t, e.s, e.pub).Servers {
		got[sv.ID] = sv.Load
	}
	if want := map[string]int{"lt-vno-001": 25, "lt-vno-002": 75, "lt-vno-003": 0}; !maps.Equal(got, want) {
		t.Fatalf("published load %v, want %v", got, want)
	}
	for in, want := range map[int]int{0: 0, 12: 0, 13: 25, 50: 50, 87: 75, 88: 100, 100: 100} {
		if l := publishedLoad(serverlist.Server{Load: in, Ownership: "owned"}); l != want {
			t.Errorf("publishedLoad(%d) = %d, want %d", in, l, want)
		}
	}
}

// The configured lifetime never exceeds what clients accept.
func TestListLifetimeClamped(t *testing.T) {
	e := setup(t)
	cfg := e.s.cfg
	cfg.ListTTL = 365 * 24 * time.Hour
	s := New(cfg, e.st)
	l := listOf(t, s, e.pub)
	if l.Expires.Sub(l.GeneratedAt) > serverlist.MaxListLifetime {
		t.Fatalf("lifetime %s", l.Expires.Sub(l.GeneratedAt))
	}
}
