// Package tunnel brings a WireGuard tunnel up and down on the host and owns the
// network-level protections that go with it: the kill switch, DNS leak
// protection and IPv6 leak protection.
//
// Every backend follows the same order so that a failure part-way through
// fails closed rather than open:
//
//  1. install the blocking firewall (if the kill switch is on),
//  2. create the interface and configure WireGuard,
//  3. add addresses, routes and DNS.
//
// Teardown reverses it; with the kill switch in "always" mode the block stays.
package tunnel

import (
	"net/netip"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
)

const InterfaceName = "Halyard"

type Options struct {
	// KillSwitch blocks all traffic that does not go through the tunnel.
	KillSwitch bool
	// AllowLAN lets traffic to private address ranges bypass the tunnel and
	// the kill switch (printers, NAS). DNS to the LAN stays blocked.
	AllowLAN bool
	// Exclude are destination prefixes routed outside the tunnel (IP-based
	// split tunnelling). Linux only for now.
	Exclude []netip.Prefix
}

type Stats struct {
	RxBytes       uint64    `json:"rxBytes"`
	TxBytes       uint64    `json:"txBytes"`
	LastHandshake time.Time `json:"lastHandshake"`
}

// BlockRules describe the "blocked" state used when there is no tunnel but
// the kill switch must keep traffic from leaving: only loopback, DHCP/ND and
// the listed hosts the daemon itself needs (VPN endpoints, control plane).
//
// Server addresses come from the signed list, which a compromised control
// plane could alter, so each hole is as narrow as the service behind it:
// VPN endpoints (WireGuard, latency echo, multihop) are UDP only, the
// control plane (HTTPS, resolved locally from the configured URL) TCP only.
type BlockRules struct {
	Allow    []netip.AddrPort // UDP: VPN servers' WireGuard, echo and multihop ports
	Control  []netip.AddrPort // TCP: the control plane
	AllowLAN bool
}

type Backend interface {
	Up(cfg *wgconf.Config, endpoint netip.AddrPort, opts Options) error
	Down() error
	Stats() (Stats, error)
	// Block installs (or replaces) the blocked state. Unblock removes it.
	Block(r BlockRules) error
	Unblock() error
	// Protections reports which protections are verified active right now,
	// read back from the OS rather than from what was requested.
	Protections() Protections
}

// Persistent is implemented by backends whose blocked state can outlive the
// service (kill switch "always"). Linux needs none: its nftables tables
// already stay when the process exits.
type Persistent interface {
	SetPersistent(on bool) error
}

type Protections struct {
	KillSwitch   bool `json:"killSwitch"`
	DNSProtected bool `json:"dnsProtected"`
	IPv6Blocked  bool `json:"ipv6Protected"`
	Blocking     bool `json:"blocking"`
}

var lanPrefixes = []netip.Prefix{
	netip.MustParsePrefix("10.0.0.0/8"),
	netip.MustParsePrefix("172.16.0.0/12"),
	netip.MustParsePrefix("192.168.0.0/16"),
	netip.MustParsePrefix("169.254.0.0/16"),
	netip.MustParsePrefix("fe80::/10"),
	netip.MustParsePrefix("fc00::/7"),
}
