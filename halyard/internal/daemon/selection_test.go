package daemon

import (
	"testing"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

func sv(id, cc string, lat float64, load int) ServerView {
	return ServerView{Server: serverlist.Server{ID: id, Country: cc, PhysicalCountry: cc, City: "X", Load: load}, LatencyMs: lat}
}

func TestPickPrefersMeasuredQualityOverProximity(t *testing.T) {
	views := []ServerView{
		sv("lt-vno-001", "LT", 8, 90), // closest but nearly full
		sv("pl-waw-001", "PL", 20, 10),
		sv("de-fra-001", "DE", 30, 5),
		sv("us-nyc-001", "US", -1, 0), // never measured
	}
	got := pick(views, "")
	if got[0].ID != "pl-waw-001" {
		t.Fatalf("expected Warsaw first, got %s (%.1f)", got[0].ID, score(got[0]))
	}
	if got[len(got)-1].ID != "us-nyc-001" {
		t.Fatalf("unmeasured server should rank last")
	}
}

func TestPickSkipsFullAndPenalisesFailures(t *testing.T) {
	a, b := sv("de-fra-001", "DE", 10, 96), sv("de-ber-001", "DE", 25, 20)
	c := sv("de-muc-001", "DE", 12, 10)
	c.Failures = 2
	got := pick([]ServerView{a, b, c}, "de")
	if got[0].ID != "de-ber-001" {
		t.Fatalf("got %s", got[0].ID)
	}
}

func TestPickExplicitServerAndCity(t *testing.T) {
	views := []ServerView{sv("de-fra-001", "DE", 10, 0), sv("de-ber-001", "DE", 5, 0)}
	if got := pick(views, "de-fra-001"); len(got) != 1 || got[0].ID != "de-fra-001" {
		t.Fatal("explicit server not honoured")
	}
	views[1].City = "Berlin"
	if got := pick(views, "DE/Berlin"); len(got) != 1 || got[0].ID != "de-ber-001" {
		t.Fatal("city target")
	}
	if got := pick(views, "FR"); len(got) != 0 {
		t.Fatal("country with no servers must give no candidates, not a substitute")
	}
}
