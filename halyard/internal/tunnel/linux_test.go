//go:build linux

package tunnel

import (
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
		"block":                blockRules(BlockRules{Allow: []netip.AddrPort{netip.MustParseAddrPort("203.0.113.1:51820")}, AllowLAN: true}),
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
