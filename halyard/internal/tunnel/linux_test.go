//go:build linux

package tunnel

import (
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"

	"bytes"
	"net/netip"
	"os"
	"os/exec"
	"strings"
	"testing"
)

func rulesets() map[string]string {
	ex := Options{KillSwitch: true, AllowLAN: true, Exclude: []netip.Prefix{netip.MustParsePrefix("198.51.100.0/24")}}
	return map[string]string{
		"protect, kill switch": protectRules(nil, netip.AddrPort{}, ex),
		"protect, no kill":     protectRules(nil, netip.AddrPort{}, Options{}),
		"block":                blockRules(BlockRules{Allow: []netip.AddrPort{netip.MustParseAddrPort("203.0.113.1:51820")}, Control: []netip.AddrPort{netip.MustParseAddrPort("192.0.2.10:443")}, AllowLAN: true}),
	}
}

// Inbound connections through the tunnel are refused; forwarded traffic
// (containers, VMs) obeys the kill switch.
func TestRulesetShape(t *testing.T) {
	for name, r := range rulesets() {
		if strings.Contains(r, "iifname \""+linuxIfName+"\" accept") {
			t.Errorf("%s: accepts every packet arriving through the tunnel", name)
		}
		if !strings.Contains(r, "hook forward") {
			t.Errorf("%s: no forward chain", name)
		}
		if name != "protect, no kill" && !strings.Contains(r[strings.Index(r, "hook forward"):], "policy drop") {
			t.Errorf("%s: forwarded traffic not dropped by default", name)
		}
	}
}

// The rulesets parse (nft -c checks without applying; needs root).
func TestRulesetSyntax(t *testing.T) {
	if os.Geteuid() != 0 {
		t.Skip("needs root")
	}
	if _, err := exec.LookPath("nft"); err != nil {
		t.Skip("no nft")
	}
	for name, r := range rulesets() {
		cmd := exec.Command("nft", "-c", "-f", "-")
		cmd.Stdin = strings.NewReader(r)
		var e bytes.Buffer
		cmd.Stderr = &e
		if err := cmd.Run(); err != nil {
			t.Errorf("%s: %v: %s\n%s", name, err, e.String(), r)
		}
	}
}

// VPN server endpoints come from a list a compromised control plane could
// alter: the blocked state opens only UDP to them (every service there is
// UDP), never TCP. Only the control plane gets TCP.
func TestBlockServerEndpointsUDPOnly(t *testing.T) {
	r := blockRules(BlockRules{
		Allow:   []netip.AddrPort{netip.MustParseAddrPort("1.1.1.1:443"), netip.MustParseAddrPort("[2001:db8::1]:51820")},
		Control: []netip.AddrPort{netip.MustParseAddrPort("192.0.2.10:443")},
	})
	for _, l := range strings.Split(r, "\n") {
		if strings.Contains(l, "tcp dport") && !strings.Contains(l, "192.0.2.10") {
			t.Errorf("TCP hole for a server endpoint: %q", strings.TrimSpace(l))
		}
	}
	for _, want := range []string{
		"ip daddr 1.1.1.1 udp dport 443 accept",
		"ip6 daddr 2001:db8::1 udp dport 51820 accept",
		"ip daddr 192.0.2.10 tcp dport 443 accept",
	} {
		if !strings.Contains(r, want) {
			t.Errorf("missing %q", want)
		}
	}
	if strings.Contains(r, "192.0.2.10 udp") {
		t.Error("control plane opened for UDP")
	}
}

// Kill switch off, tunnel up: IPv4 that would leave outside the tunnel
// (a rogue DHCP server's more specific routes, mDNS/LLMNR) is dropped
// after the exceptions (loopback, the tunnel, WireGuard's own packets,
// DHCP, LAN when allowed, excluded prefixes).
func TestNoKillSwitchStillDropsRouteLeaks(t *testing.T) {
	r := protectRules(nil, netip.AddrPort{}, Options{AllowLAN: true, Exclude: []netip.Prefix{netip.MustParsePrefix("198.51.100.0/24")}})
	out := r[strings.Index(r, "chain output"):strings.Index(r, "chain input")]
	drop := strings.Index(out, "meta nfproto ipv4 counter drop")
	if drop < 0 {
		t.Fatalf("no IPv4 leak drop without the kill switch:\n%s", out)
	}
	for _, before := range []string{"oifname \"lo\" accept", "oifname \"" + linuxIfName + "\" accept", "meta mark 51820 accept",
		"udp sport 68 udp dport 67 accept", "ip daddr 192.168.0.0/16 accept", "ip daddr 198.51.100.0/24 accept", "halyard-dns"} {
		i := strings.Index(out, before)
		if i < 0 || i > drop {
			t.Errorf("%q must come before the leak drop", before)
		}
	}
	if !strings.Contains(out, "halyard-ipv6") {
		t.Error("IPv6 leak drop lost")
	}
	if strings.Contains(r, "policy drop") {
		t.Error("kill switch off must not change the chains' policy")
	}
	// Forwarded traffic too, after the tunnel and LAN accepts (red team H-4).
	fwd := r[strings.Index(r, "chain forward"):]
	fd := strings.Index(fwd, "meta nfproto ipv4 counter drop")
	if fd < 0 || !strings.Contains(fwd, "halyard-ipv6") {
		t.Fatalf("no leak drops for forwarded traffic:\n%s", fwd)
	}
	for _, before := range []string{"oifname \"" + linuxIfName + "\" accept", "ip daddr 192.168.0.0/16 accept"} {
		if i := strings.Index(fwd, before); i < 0 || i > fd {
			t.Errorf("forward: %q must come before the leak drop", before)
		}
	}
}

// A config that splits IPv4 into halves is a full IPv4 tunnel (red team H-4).
func TestFullV4Split(t *testing.T) {
	for _, c := range []struct {
		ips  string
		want bool
	}{
		{"0.0.0.0/0", true},
		{"0.0.0.0/1,128.0.0.0/1", true},
		{"128.0.0.0/1,0.0.0.0/2,64.0.0.0/2,::/0", true},
		{"0.0.0.0/1", false},
		{"0.0.0.0/1,192.0.0.0/2", false},
		{"10.0.0.0/8,::/0", false},
	} {
		cfg := &wgconf.Config{}
		for _, p := range strings.Split(c.ips, ",") {
			cfg.Peer.AllowedIPs = append(cfg.Peer.AllowedIPs, netip.MustParsePrefix(p))
		}
		if got := fullV4(cfg); got != c.want {
			t.Errorf("%s: %v, want %v", c.ips, got, c.want)
		}
	}
}
