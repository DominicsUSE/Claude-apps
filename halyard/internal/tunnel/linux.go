//go:build linux

package tunnel

import (
	"bufio"
	"bytes"
	"cmp"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/vishvananda/netlink"
	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/netutil"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
)

// Linux backend: wireguard-go in userspace (works with or without the kernel
// module), policy routing the same way wg-quick does (fwmark + suppress
// prefix length 0, so the encrypted packets never loop into the tunnel), and
// nftables for the kill switch and leak protection.
const (
	linuxIfName  = "halyard0"
	fwMark       = 51820
	routeTable   = 51820
	prioExclude  = 32050
	prioSuppress = 32100
	prioTunnel   = 32101
	nftTable     = "halyard"
	nftBlock     = "halyard_block"
)

type linuxBackend struct {
	mu       sync.Mutex
	dev      *device.Device
	tun      tun.Device
	dns      *dnsState
	stateDir string
	cfg      *wgconf.Config
}

func New(stateDir string) (Backend, error) {
	if _, err := exec.LookPath("nft"); err != nil {
		return nil, errors.New("nftables (nft) is required for the kill switch")
	}
	return &linuxBackend{stateDir: stateDir}, nil
}

func (b *linuxBackend) Up(cfg *wgconf.Config, endpoint netip.AddrPort, opts Options) (err error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.dev != nil {
		return errors.New("tunnel already up")
	}
	if err := cfg.Validate(); err != nil {
		return err
	}
	defer func() {
		if err != nil {
			b.teardown(opts.KillSwitch)
		}
	}()

	// 1. Firewall first.
	if err := nftApply(protectRules(cfg, endpoint, opts)); err != nil {
		return fmt.Errorf("firewall: %w", err)
	}

	// 2. Interface + WireGuard.
	mtu := cfg.MTU
	if mtu == 0 {
		mtu = 1420
	}
	t, err := tun.CreateTUN(linuxIfName, mtu)
	if err != nil {
		return fmt.Errorf("create tun: %w", err)
	}
	b.tun = t
	logger := &device.Logger{Verbosef: device.DiscardLogf, Errorf: device.DiscardLogf}
	b.dev = device.NewDevice(t, conn.NewDefaultBind(), logger)
	if err := b.dev.IpcSet(fmt.Sprintf("fwmark=%d\n", fwMark) + cfg.UAPI(endpoint)); err != nil {
		return fmt.Errorf("configure wireguard: %w", err)
	}
	if err := b.dev.Up(); err != nil {
		return err
	}

	// 3. Addresses, routes, DNS.
	link, err := netlink.LinkByName(linuxIfName)
	if err != nil {
		return err
	}
	v6 := netutil.IPv6Available()
	for _, a := range cfg.Addresses {
		if a.Addr().Is6() && !v6 {
			continue // no IPv6 stack on this host: nothing to route or leak
		}
		ad := &netlink.Addr{IPNet: prefixToIPNet(a)}
		if a.Addr().Is6() {
			ad.Flags = unix.IFA_F_NODAD // a tunnel address: no duplicate detection delay
		}
		if err := netlink.AddrAdd(link, ad); err != nil {
			return fmt.Errorf("add address %v: %w", a, err)
		}
	}
	if err := netlink.LinkSetUp(link); err != nil {
		return err
	}
	if err := addRoutes(link, cfg, opts); err != nil {
		return fmt.Errorf("routes: %w", err)
	}
	if len(cfg.DNS) > 0 {
		d, err := setDNS(b.stateDir, cfg.DNS)
		if err != nil {
			return fmt.Errorf("dns: %w", err)
		}
		b.dns = d
	}
	b.cfg = cfg
	return nil
}

func addRoutes(link netlink.Link, cfg *wgconf.Config, opts Options) error {
	v6 := netutil.IPv6Available()
	for _, p := range cfg.Peer.AllowedIPs {
		if p.Addr().Is6() && !v6 {
			continue
		}
		r := &netlink.Route{LinkIndex: link.Attrs().Index, Dst: prefixToIPNet(p), Table: routeTable}
		if err := netlink.RouteReplace(r); err != nil {
			return err
		}
	}
	fams := []int{netlink.FAMILY_V4}
	if v6 {
		fams = append(fams, netlink.FAMILY_V6)
	}
	for _, fam := range fams {
		for _, ex := range opts.Exclude {
			if (fam == netlink.FAMILY_V4) != ex.Addr().Is4() {
				continue
			}
			r := netlink.NewRule()
			r.Family, r.Priority, r.Table, r.Dst = fam, prioExclude, 254, prefixToIPNet(ex)
			if err := netlink.RuleAdd(r); err != nil {
				return err
			}
		}
		r := netlink.NewRule()
		r.Family, r.Priority, r.Table, r.SuppressPrefixlen = fam, prioSuppress, 254, 0
		if err := netlink.RuleAdd(r); err != nil {
			return err
		}
		r = netlink.NewRule()
		r.Family, r.Priority, r.Table, r.Mark, r.Invert = fam, prioTunnel, routeTable, fwMark, true
		r.Mask = ptr(uint32(0xffffffff))
		if err := netlink.RuleAdd(r); err != nil {
			return err
		}
	}
	return nil
}

func ptr[T any](v T) *T { return &v }

func delRules() {
	for _, fam := range []int{netlink.FAMILY_V4, netlink.FAMILY_V6} {
		rules, _ := netlink.RuleList(fam)
		for _, r := range rules {
			if r.Priority == prioExclude || r.Priority == prioSuppress || r.Priority == prioTunnel {
				r := r
				netlink.RuleDel(&r)
			}
		}
	}
}

func (b *linuxBackend) Down() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.teardown(false)
	return nil
}

// teardown removes everything in reverse order. keepFirewall leaves the
// protection table in place so a failed Up does not briefly open traffic;
// the daemon then switches to the blocked state.
func (b *linuxBackend) teardown(keepFirewall bool) {
	if b.dns != nil {
		b.dns.restore()
		b.dns = nil
	}
	delRules()
	if b.dev != nil {
		b.dev.Close() // also closes the tun device
		b.dev, b.tun = nil, nil
	} else if b.tun != nil {
		b.tun.Close()
		b.tun = nil
	}
	if l, err := netlink.LinkByName(linuxIfName); err == nil {
		netlink.LinkDel(l)
	}
	if !keepFirewall {
		nftDelete(nftTable)
	}
	b.cfg = nil
}

func (b *linuxBackend) Stats() (Stats, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	var s Stats
	if b.dev == nil {
		return s, errors.New("tunnel down")
	}
	out, err := b.dev.IpcGet()
	if err != nil {
		return s, err
	}
	var sec, nsec int64
	sc := bufio.NewScanner(strings.NewReader(out))
	for sc.Scan() {
		k, v, _ := strings.Cut(sc.Text(), "=")
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			continue
		}
		switch k {
		case "rx_bytes":
			s.RxBytes += uint64(n) // #nosec G115 -- n >= 0 checked above
		case "tx_bytes":
			s.TxBytes += uint64(n) // #nosec G115 -- n >= 0 checked above
		case "last_handshake_time_sec":
			sec = n
		case "last_handshake_time_nsec":
			nsec = n
		}
	}
	if sec > 0 {
		s.LastHandshake = time.Unix(sec, nsec)
	}
	return s, nil
}

func (b *linuxBackend) Block(r BlockRules) error { return nftApply(blockRules(r)) }
func (b *linuxBackend) Unblock() error           { nftDelete(nftBlock); return nil }

func (b *linuxBackend) Protections() Protections {
	var p Protections
	if out, err := exec.Command("nft", "list", "table", "inet", nftTable).Output(); err == nil {
		s := string(out)
		p.KillSwitch = strings.Contains(s, "policy drop")
		p.DNSProtected = strings.Contains(s, "halyard-dns")
		p.IPv6Blocked = strings.Contains(s, "halyard-ipv6") || p.KillSwitch
	}
	if _, err := exec.Command("nft", "list", "table", "inet", nftBlock).Output(); err == nil {
		p.Blocking = true
	}
	b.mu.Lock()
	if b.dns == nil {
		p.DNSProtected = false
	}
	b.mu.Unlock()
	return p
}

// ---- nftables ----

func protectRules(cfg *wgconf.Config, ep netip.AddrPort, opts Options) string {
	var o, i strings.Builder
	o.WriteString("oifname \"lo\" accept\n")
	o.WriteString("oifname \"" + linuxIfName + "\" accept\n")
	// The tunnel's own encrypted packets carry the fwmark.
	fmt.Fprintf(&o, "meta mark %d accept\n", fwMark)
	// DNS leak protection: nothing on port 53 leaves outside the tunnel.
	o.WriteString("udp dport { 53, 853 } counter drop comment \"halyard-dns\"\n")
	o.WriteString("tcp dport { 53, 853 } counter drop comment \"halyard-dns\"\n")
	o.WriteString("udp sport 68 udp dport 67 accept\nudp sport 546 udp dport 547 accept\n")
	o.WriteString("icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert } accept\n")
	// Only replies come in through the tunnel: the server (or anyone who
	// took it over) cannot open connections to services on this computer.
	i.WriteString("iifname \"lo\" accept\n")
	i.WriteString("ct state established,related accept\n")
	i.WriteString("iifname \"" + linuxIfName + "\" counter drop comment \"halyard-tunnel-inbound\"\n")
	i.WriteString("udp sport 67 udp dport 68 accept\nudp sport 547 udp dport 546 accept\n")
	i.WriteString("icmpv6 type { nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept\n")
	allow := append([]netip.Prefix(nil), opts.Exclude...)
	if opts.AllowLAN {
		allow = append(allow, lanPrefixes...)
	}
	for _, p := range allow {
		fam := "ip"
		if p.Addr().Is6() {
			fam = "ip6"
		}
		fmt.Fprintf(&o, "%s daddr %s accept\n", fam, p)
		fmt.Fprintf(&i, "%s saddr %s accept\n", fam, p)
	}
	// Forwarded traffic (containers, VMs, a shared connection) obeys the
	// same rule as this computer's own: through the tunnel or not at all.
	var f strings.Builder
	f.WriteString("oifname \"" + linuxIfName + "\" accept\n")
	f.WriteString("iifname \"" + linuxIfName + "\" ct state established,related accept\n")
	f.WriteString("iifname \"" + linuxIfName + "\" counter drop comment \"halyard-tunnel-inbound\"\n")
	for _, p := range allow {
		fam := "ip"
		if p.Addr().Is6() {
			fam = "ip6"
		}
		fmt.Fprintf(&f, "%s daddr %s accept\n", fam, p)
		fmt.Fprintf(&f, "%s saddr %s ct state established,related accept\n", fam, p)
	}
	policy := "accept"
	if opts.KillSwitch {
		policy = "drop"
	} else {
		// Without the kill switch IPv6 outside the tunnel is still blocked
		// (link-local and ND excepted) so a v4-only tunnel cannot leak v6.
		o.WriteString("meta nfproto ipv6 ip6 daddr != fe80::/10 counter drop comment \"halyard-ipv6\"\n")
		// Forwarded traffic (containers, VMs, a shared connection) the same
		// way (red team H-4).
		f.WriteString("meta nfproto ipv6 ip6 daddr != fe80::/10 counter drop comment \"halyard-ipv6\"\n")
		// IPv4 too, while the tunnel is up: the routing rules defer to any
		// more specific route in the main table (suppress_prefixlength 0),
		// so a rogue DHCP server pushing classless routes (option 121,
		// 0.0.0.0/1 + 128.0.0.0/1) would otherwise pull all traffic out of
		// the tunnel in cleartext. This also keeps multicast name lookups
		// (mDNS, LLMNR) off the local network. "Off" still means no
		// blocking while disconnected: this table only exists while up.
		if cfg == nil || fullV4(cfg) {
			o.WriteString("meta nfproto ipv4 counter drop comment \"halyard-leak\"\n")
			f.WriteString("meta nfproto ipv4 counter drop comment \"halyard-leak\"\n")
		}
	}
	return fmt.Sprintf(`table inet %[1]s {
	chain output {
		type filter hook output priority 0; policy %[2]s;
		%[3]s
	}
	chain input {
		type filter hook input priority 0; policy %[2]s;
		%[4]s
	}
	chain forward {
		type filter hook forward priority 0; policy %[2]s;
		%[5]s
	}
}
`, nftTable, policy, indent(o.String()), indent(i.String()), indent(f.String()))
}

// fullV4 reports whether the peer's allowed addresses cover all of IPv4,
// as 0.0.0.0/0 or split (0.0.0.0/1 + 128.0.0.0/1, as some providers write
// their configs).
func fullV4(cfg *wgconf.Config) bool {
	type span struct{ lo, hi uint64 }
	var l []span
	for _, p := range cfg.Peer.AllowedIPs {
		if !p.Addr().Is4() {
			continue
		}
		b := p.Masked().Addr().As4()
		lo := uint64(binary.BigEndian.Uint32(b[:]))
		l = append(l, span{lo, lo + 1<<(32-p.Bits())})
	}
	slices.SortFunc(l, func(a, b span) int { return cmp.Compare(a.lo, b.lo) })
	var end uint64
	for _, s := range l {
		if s.lo > end {
			return false
		}
		end = max(end, s.hi)
	}
	return end == 1<<32
}

func blockRules(r BlockRules) string {
	var o strings.Builder
	o.WriteString("oifname \"lo\" accept\n")
	// While a new tunnel is being brought up both tables exist; the tunnel
	// and its encrypted packets must pass this one too.
	o.WriteString("oifname \"" + linuxIfName + "\" accept\n")
	fmt.Fprintf(&o, "meta mark %d accept\n", fwMark)
	o.WriteString("udp sport 68 udp dport 67 accept\nudp sport 546 udp dport 547 accept\n")
	o.WriteString("icmpv6 type { nd-router-solicit, nd-neighbor-solicit, nd-neighbor-advert } accept\n")
	for _, ap := range r.Allow {
		fam := "ip"
		if ap.Addr().Is6() {
			fam = "ip6"
		}
		fmt.Fprintf(&o, "%s daddr %s udp dport %d accept\n", fam, ap.Addr(), ap.Port())
	}
	for _, ap := range r.Control {
		fam := "ip"
		if ap.Addr().Is6() {
			fam = "ip6"
		}
		fmt.Fprintf(&o, "%s daddr %s tcp dport %d accept\n", fam, ap.Addr(), ap.Port())
	}
	if r.AllowLAN {
		o.WriteString("udp dport { 53, 853 } drop\ntcp dport { 53, 853 } drop\n")
		for _, p := range lanPrefixes {
			fam := "ip"
			if p.Addr().Is6() {
				fam = "ip6"
			}
			fmt.Fprintf(&o, "%s daddr %s accept\n", fam, p)
		}
	}
	return fmt.Sprintf(`table inet %[1]s {
	chain output {
		type filter hook output priority -10; policy drop;
		%[2]s
	}
	chain input {
		type filter hook input priority -10; policy drop;
		iifname "lo" accept
		ct state established,related accept
		udp sport 67 udp dport 68 accept
		icmpv6 type { nd-router-advert, nd-neighbor-solicit, nd-neighbor-advert } accept
	}
	chain forward {
		type filter hook forward priority -10; policy drop;
		oifname "%[3]s" accept
		iifname "%[3]s" ct state established,related accept
	}
}
`, nftBlock, indent(o.String()), linuxIfName)
}

func indent(s string) string { return strings.ReplaceAll(strings.TrimSpace(s), "\n", "\n\t\t") }

// nftApply replaces a table atomically: the delete and the add run in one
// nft transaction, so there is no instant without rules.
func nftApply(ruleset string) error {
	name := strings.Fields(ruleset)[2]
	script := fmt.Sprintf("table inet %s\ndelete table inet %s\n%s", name, name, ruleset)
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(script)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("nft: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

func nftDelete(table string) {
	exec.Command("nft", "delete", "table", "inet", table).Run()
}

func prefixToIPNet(p netip.Prefix) *net.IPNet {
	return &net.IPNet{IP: p.Addr().AsSlice(), Mask: net.CIDRMask(p.Bits(), p.Addr().BitLen())}
}

// ---- DNS ----

type dnsState struct {
	backup   string
	resolved bool
	original []byte
}

func setDNS(stateDir string, servers []netip.Addr) (*dnsState, error) {
	// Configure systemd-resolved only when applications actually ask it,
	// i.e. resolv.conf points at its stub. Otherwise (no resolved, its
	// "uplink" mode, or a network namespace with its own resolv.conf) the
	// file is what applications read.
	cur, _ := os.ReadFile("/etc/resolv.conf")
	if _, err := os.Stat("/run/systemd/resolve/io.systemd.Resolve"); err == nil && strings.Contains(string(cur), "127.0.0.53") {
		if _, err := exec.LookPath("resolvectl"); err == nil {
			args := []string{"dns", linuxIfName}
			for _, s := range servers {
				args = append(args, s.String())
			}
			if err := exec.Command("resolvectl", args...).Run(); err != nil {
				return nil, err
			}
			// "~." routes every domain to this link; default-route makes it win.
			exec.Command("resolvectl", "domain", linuxIfName, "~.").Run()
			exec.Command("resolvectl", "default-route", linuxIfName, "true").Run()
			return &dnsState{resolved: true}, nil
		}
	}
	// Plain resolv.conf. Written in place (it may be a bind mount), with the
	// original kept so it is restored on disconnect or after a crash.
	orig, err := os.ReadFile("/etc/resolv.conf")
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	backup := stateDir + "/resolv.conf.halyard-backup"
	if _, err := os.Stat(backup); errors.Is(err, os.ErrNotExist) {
		if err := os.WriteFile(backup, orig, 0o600); err != nil {
			return nil, err
		}
	} else if b, err := os.ReadFile(backup); err == nil {
		orig = b // a previous run crashed while connected: keep the true original
	}
	var b strings.Builder
	b.WriteString("# Managed by Halyard VPN while connected. The original is restored on disconnect.\n")
	for _, s := range servers {
		b.WriteString("nameserver " + s.String() + "\n")
	}
	if err := os.WriteFile("/etc/resolv.conf", []byte(b.String()), 0o644); err != nil {
		return nil, err
	}
	return &dnsState{backup: backup, original: orig}, nil
}

func (d *dnsState) restore() {
	if d.resolved {
		exec.Command("resolvectl", "revert", linuxIfName).Run()
		return
	}
	if err := os.WriteFile("/etc/resolv.conf", d.original, 0o644); err == nil {
		os.Remove(d.backup)
	}
}

// Recover removes everything Halyard set up, the blocked state included.
func Recover(stateDir string) {
	RecoverAfterCrash(stateDir)
	nftDelete(nftBlock)
}

// RecoverAfterCrash restores DNS left behind by a crashed run. The firewall
// tables are deliberately not removed here: the daemon decides on startup
// whether the kill switch should keep blocking.
func RecoverAfterCrash(stateDir string) {
	backup := stateDir + "/resolv.conf.halyard-backup"
	if b, err := os.ReadFile(backup); err == nil {
		if os.WriteFile("/etc/resolv.conf", b, 0o644) == nil {
			os.Remove(backup)
		}
	}
	delRules()
	if l, err := netlink.LinkByName(linuxIfName); err == nil {
		netlink.LinkDel(l)
	}
	nftDelete(nftTable)
}
