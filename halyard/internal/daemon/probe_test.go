package daemon

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"sort"
	"sync"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/probe"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

// failUp refuses every tunnel so a connection attempt ends at once.
type failUp struct{ recBackend }

func (b *failUp) Up(*wgconf.Config, netip.AddrPort, tunnel.Options) error {
	return errors.New("no tunnel in tests")
}

func probeServer(id, cc, ip string) serverlist.Server {
	return serverlist.Server{ID: id, Country: cc, PhysicalCountry: cc, City: "C", IPv4: ip, Port: 51820, PingPort: 7, MultihopPort: 51821,
		PublicKey: "HIgo9xNzJMWLKASShiTqIybxZ0U3wGLiUeJ1PKf8ykw="}
}

// connectProbes runs one connection attempt and returns the addresses that
// received a latency probe.
func connectProbes(t *testing.T, target string, multihop bool, entry string) []string {
	t.Helper()
	var mu sync.Mutex
	var got []string
	old := udpLatency
	t.Cleanup(func() { udpLatency = old })
	udpLatency = func(_ context.Context, addr string, _ int, _, _ time.Duration) (probe.Latency, error) {
		mu.Lock()
		host, _, _ := net.SplitHostPort(addr)
		got = append(got, host)
		mu.Unlock()
		return probe.Latency{MedianMs: 10}, nil
	}
	d := newRecDaemon(t, &recBackend{})
	d.backend = &failUp{}
	d.meas, d.failures = map[string]measurement{}, map[string]int{}
	d.settings.KillSwitch = "off"
	d.settings.Multihop, d.settings.MultihopEntry = multihop, entry
	d.list = &serverlist.List{Servers: []serverlist.Server{
		probeServer("de-fra-001", "DE", "192.0.2.1"),
		probeServer("de-ber-001", "DE", "192.0.2.2"),
		probeServer("se-sto-001", "SE", "192.0.2.3"),
		probeServer("se-got-001", "SE", "192.0.2.4"),
		probeServer("ch-zrh-001", "CH", "192.0.2.5"),
	}}
	key, _ := wgtypes.GeneratePrivateKey()
	d.connectCandidates(context.Background(), key, target)
	sort.Strings(got)
	return got
}

// A server the user picked by name is never probed: the probe would hand
// it the real address just before the tunnel arrives. With multihop the
// exit never sees the real address at all.
func TestNoProbeForExplicitServer(t *testing.T) {
	if got := connectProbes(t, "de-fra-001", false, ""); len(got) != 0 {
		t.Errorf("explicit server: probes sent to %v", got)
	}
	if got := connectProbes(t, "de-fra-001", true, ""); len(got) != 0 {
		t.Errorf("explicit exit with multihop: probes sent to %v", got)
	}
	if got := connectProbes(t, "DE", true, "se-sto-001"); len(got) != 0 {
		t.Errorf("explicit entry with multihop: probes sent to %v", got)
	}
}

// Country selection measures only that country's servers; with multihop
// only entry candidates, never a possible exit.
func TestProbeOnlyCandidates(t *testing.T) {
	if got := connectProbes(t, "DE", false, ""); !slices.Equal(got, []string{"192.0.2.1", "192.0.2.2"}) {
		t.Errorf("country target probed %v", got)
	}
	got := connectProbes(t, "DE", true, "")
	for _, exit := range []string{"192.0.2.1", "192.0.2.2"} {
		if slices.Contains(got, exit) {
			t.Errorf("multihop probed exit candidate %s (all: %v)", exit, got)
		}
	}
	if len(got) == 0 {
		t.Error("multihop with an automatic entry measured no entry")
	}
	if got := connectProbes(t, "", true, ""); len(got) != 0 {
		t.Errorf("multihop quick connect probed possible exits %v", got)
	}
	if got := connectProbes(t, "", false, ""); len(got) != 5 {
		t.Errorf("quick connect probed %v", got)
	}
}
