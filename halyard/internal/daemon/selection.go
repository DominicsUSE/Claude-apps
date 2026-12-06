package daemon

import (
	"math"
	"slices"
	"strings"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

// ServerView is a server plus what this device measured about it.
type ServerView struct {
	serverlist.Server
	Virtual   bool    `json:"virtual"`
	LatencyMs float64 `json:"latencyMs"` // -1 = not measured yet / unreachable
	LossPct   float64 `json:"lossPct"`
	Favorite  bool    `json:"favorite"`
	Failures  int     `json:"failures"` // recent failed connection attempts from this device
}

type measurement struct {
	latencyMs float64
	lossPct   float64
	at        time.Time
}

// score ranks a server for automatic selection; lower is better. It combines,
// in order of weight:
//
//  1. measured latency from this device (real UDP probes, never a guess);
//  2. server load reported by the node, which inflates latency
//     progressively, because a busy server queues packets and shares its
//     uplink;
//  3. remaining capacity: nearly full servers are skipped entirely;
//  4. reliability: each recent failed attempt from this device adds a
//     penalty, so a flaky server stops being picked;
//  5. probe loss, treated like extra latency;
//  6. user preference: favourites get a small edge.
//
// Geographic proximity is not used directly because the app never looks up
// the user's location; latency already reflects distance, and better than
// geography does (routing is not straight lines). A physically closer server
// with worse measured latency loses.
func score(v ServerView) float64 {
	if v.LatencyMs < 0 || v.Load >= 95 {
		return math.Inf(1)
	}
	s := v.LatencyMs
	s *= 1 + math.Pow(float64(v.Load)/100, 2)*2 // 50% load: x1.5, 80%: x2.3
	s += v.LossPct * 10                         // 1% loss ~ 10 ms
	s += float64(v.Failures) * 80
	if v.Virtual {
		s += 5 // prefer a real in-country server when otherwise equal
	}
	if v.Favorite {
		s *= 0.9
	}
	return s
}

// pick returns candidates for a target, best first. Target is a server id,
// a country code ("DE"), "country/city" ("DE/Frankfurt") or "" for the
// fastest server anywhere.
func pick(views []ServerView, target string) []ServerView {
	var c []ServerView
	for _, v := range views {
		switch {
		case target == "":
			c = append(c, v)
		case v.ID == target:
			return []ServerView{v} // an explicit server: no silent substitution
		case strings.EqualFold(v.Country, target):
			c = append(c, v)
		case strings.Contains(target, "/"):
			cc, city, _ := strings.Cut(target, "/")
			if strings.EqualFold(v.Country, cc) && strings.EqualFold(v.City, city) {
				c = append(c, v)
			}
		}
	}
	slices.SortStableFunc(c, func(a, b ServerView) int {
		sa, sb := score(a), score(b)
		switch {
		case sa < sb:
			return -1
		case sa > sb:
			return 1
		}
		// Unmeasured: fall back to load so the least busy is tried first.
		return a.Load - b.Load
	})
	return c
}
