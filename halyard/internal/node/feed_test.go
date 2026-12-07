//go:build linux

package node

import (
	"net/netip"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/control"
)

// A peer set that would hand one device's address to another peer, or give
// a peer more than its own address, is refused whole: the peers applied
// before stay as they were, and the old lease keeps running out on time.
func TestFeedWithForeignAddressRefused(t *testing.T) {
	for name, bad := range map[string]func(victim control.PeerEntry) []control.PeerEntry{
		"victim's IPv4 under another key": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: v.IPv4, IPv6: "fd68:616c::77/128"}}
		},
		"victim's IPv6 under another key": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "10.64.0.77/32", IPv6: v.IPv6}}
		},
		"same key twice": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: v.PublicKey, IPv4: "10.64.0.77/32", IPv6: "fd68:616c::77/128"}}
		},
		"wider than one address": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "10.64.0.0/24", IPv6: "fd68:616c::77/128"}}
		},
		"default route": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "0.0.0.0/0", IPv6: "::/0"}}
		},
		"outside the tunnel range": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "192.168.1.10/32", IPv6: "2001:db8::1/128"}}
		},
		"the node's gateway": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "10.64.0.1/32", IPv6: "fd68:616c::77/128"}}
		},
		"a resolver address": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "10.64.0.77/32", IPv6: "fd68:616c::53:1/128"}}
		},
		"IPv6 in the IPv4 field": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "::ffff:10.64.0.77/128", IPv6: "fd68:616c::77/128"}}
		},
		"unparseable address": func(v control.PeerEntry) []control.PeerEntry {
			return []control.PeerEntry{v, {PublicKey: peerKey(), IPv4: "10.64.0.77", IPv6: "fd68:616c::77/128"}}
		},
	} {
		e := newLeaseEnv(t)
		if err := e.sync(); err != nil || e.peers() != 1 {
			t.Fatalf("%s: first sync: %v, %d peers", name, err, e.peers())
		}
		victim := e.cp.feed.Peers[0]
		e.wait(300 * time.Second)
		until := e.a.leaseUntil
		e.cp.mu.Lock()
		e.cp.feed.Revision = 2
		e.cp.feed.Peers = bad(victim)
		e.cp.mu.Unlock()
		if err := e.sync(); err == nil || !strings.Contains(err.Error(), "peer set refused") {
			t.Errorf("%s: accepted (%v)", name, err)
		}
		if e.peers() != 1 || e.wg.peers[0].PublicKey.String() != victim.PublicKey || !e.a.leaseUntil.Equal(until) {
			t.Errorf("%s: peer set or lease changed: %+v", name, e.wg.peers)
		}
		if e.wait(301 * time.Second); e.peers() != 0 {
			t.Errorf("%s: peers kept past the lease", name)
		}
	}
}

func TestFeedOrdinaryAccepted(t *testing.T) {
	ok := []control.PeerEntry{
		{PublicKey: peerKey(), IPv4: "10.64.0.2/32", IPv6: "fd68:616c::2/128"},
		{PublicKey: peerKey(), IPv4: "10.127.254.255/32", IPv6: "fd68:616c::3ffe:ff/128"},
		{PublicKey: peerKey(), IPv4: "10.64.0.3/32"},   // no IPv6 address
		{PublicKey: "not a key", IPv4: "10.64.0.2/32"}, // skipped, as before
	}
	if err := checkFeed(ok); err != nil {
		t.Fatal(err)
	}
}

func TestHomePrefixes6(t *testing.T) {
	var in []netip.Addr
	for _, s := range []string{
		"2001:db8:aa:bb10::5",            // home LAN /64
		"2001:db8:aa:bb10:1234:5678:9:a", // same /56
		"2001:db8:aa:bbff::1",            // same /56, other /64
		"2001:db8:cc:dd00::1",            // second prefix
		"fd00::1", "fe80::1", "::1",      // not global
		"fd68:616c::1", // the tunnel
		"10.0.0.1",
	} {
		in = append(in, netip.MustParseAddr(s))
	}
	got := strings.Join(homePrefixes6(in), " ")
	if got != "2001:db8:aa:bb00::/56 2001:db8:cc:dd00::/56" {
		t.Fatalf("got %s", got)
	}
}

// The on-link sets (and a home's IPv6 prefixes) are refreshed on every
// sync, lease renewals included, not only when the peer set changes.
func TestOnLinkRefreshedOnRenewal(t *testing.T) {
	var scripts []string
	old := runNft
	runNft = func(s string) error { scripts = append(scripts, s); return nil }
	t.Cleanup(func() { runNft = old })
	e := newLeaseEnv(t)
	e.a.cfg.PublicHostname = "home.example"
	if err := e.sync(); err != nil {
		t.Fatal(err)
	}
	if len(scripts) == 0 || !strings.Contains(strings.Join(scripts, ""), "onlink4") || !strings.Contains(strings.Join(scripts, ""), "home6") {
		t.Fatalf("on-link sets not applied: %q", scripts)
	}
	// The routing table changed meanwhile (simulated by forgetting what
	// was applied); a renewal, with no new peer set, applies it again.
	e.a.onlink, e.a.home6, scripts = "", "", nil
	e.wait(10 * time.Second)
	if err := e.sync(); err != nil {
		t.Fatal(err)
	}
	if len(scripts) != 2 {
		t.Fatalf("renewal did not refresh the sets: %q", scripts)
	}
}

// The firewall and resolver configuration provision-node.sh writes.
func TestProvisionScriptRules(t *testing.T) {
	b, err := os.ReadFile("../../deploy/provision-node.sh")
	if err != nil {
		t.Fatal(err)
	}
	s := string(b)
	if _, err := exec.LookPath("bash"); err == nil {
		if out, err := exec.Command("bash", "-n", "../../deploy/provision-node.sh").CombinedOutput(); err != nil {
			t.Fatalf("provision-node.sh: %v %s", err, out)
		}
	}
	for _, want := range []string{
		// D-1: home router's public address, the home's IPv6 prefix, the node itself
		`set wan4 { type ipv4_addr; }`,
		`set home6 { type ipv6_addr; flags interval; auto-merge; }`,
		`iifname \"wg0\" ip daddr @wan4 drop`,
		`iifname \"wg0\" ip6 daddr @home6 drop`,
		`iifname "wg0" fib daddr type local drop`,
		// D-6: the redirected control-plane connection gets past the input chain
		`iifname \"wg0\" tcp dport $CTLPORT ct status dnat accept`,
		// F-10: and reaches the control plane from the gateway address
		`iifname \"wg0\" tcp dport $CTLPORT ct status dnat snat ip to 10.64.0.1`,
		// D-8: per-source limits
		`update @ssh4 { ip saddr limit rate over 10/minute burst 5 packets } drop`,
		`update @ssh6 { ip6 saddr and ffff:ffff:ffff:ffff:: limit rate over 10/minute burst 5 packets } drop`,
		`update @probe4 { ip saddr and 255.255.255.0 limit rate over 50/second burst 50 packets } drop`,
		`update @probe6 { ip6 saddr and ffff:ffff:ffff:ffff:: limit rate over 50/second burst 50 packets } drop`,
		`udp dport 51821 limit rate 2000/second burst 200 packets accept`,
	} {
		if !strings.Contains(s, want) {
			t.Errorf("provision-node.sh lacks %s", want)
		}
	}
	// D-1: the home address set is kept filled on every home server, not
	// only with --control-port.
	if strings.Count(s, `if [ -n "$CTLPORT" ]`) != 1 || !strings.Contains(s, "ExecStartPost=-/usr/local/sbin/halyard-wan4") {
		t.Error("@wan4 is not filled on every home server")
	}
	// D-5: unbound never queries, nor accepts answers pointing into, private ranges.
	for _, r := range []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "100.64.0.0/10", "127.0.0.0/8", "0.0.0.0/8", "fc00::/7", "fe80::/10", "::1/128"} {
		for _, opt := range []string{"do-not-query-address: ", "private-address: "} {
			if !strings.Contains(s, opt+r+"\n") {
				t.Errorf("unbound config lacks %s%s", opt, r)
			}
		}
	}
}

// A later feed cannot hand a device's address to another key by moving the
// device to a new address in the same feed: the device's peer is
// reconfigured, so no address ends up on two peers (red team H-1).
func TestFeedTwoStepAddressTakeover(t *testing.T) {
	e := newLeaseEnv(t)
	if err := e.sync(); err != nil || e.peers() != 1 {
		t.Fatalf("first sync: %v", err)
	}
	victim := e.cp.feed.Peers[0]
	e.wait(10 * time.Second)
	e.cp.mu.Lock()
	e.cp.feed.Revision = 2
	e.cp.feed.Peers = []control.PeerEntry{
		{PublicKey: victim.PublicKey, IPv4: "10.64.9.9/32", IPv6: "fd68:616c::999/128"},
		{PublicKey: peerKey(), IPv4: victim.IPv4, IPv6: victim.IPv6},
	}
	e.cp.mu.Unlock()
	if err := e.sync(); err != nil {
		t.Fatal(err)
	}
	seen := map[string]int{}
	for _, p := range e.wg.peers {
		for _, n := range p.AllowedIPs {
			if seen[n.String()]++; seen[n.String()] > 1 {
				t.Fatalf("%s is on two peers", n.String())
			}
		}
	}
	if len(seen) != 4 {
		t.Fatalf("addresses on the device: %v", seen)
	}
	// Unchanged peers are not reconfigured on the next sync.
	e.wait(10 * time.Second)
	before := len(e.wg.peers)
	if err := e.sync(); err != nil || len(e.wg.peers) != before {
		t.Fatalf("resync: %v", err)
	}
}
