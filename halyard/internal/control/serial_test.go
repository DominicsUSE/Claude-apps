package control

import (
	"crypto/ed25519"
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
