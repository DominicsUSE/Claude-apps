//go:build linux

// Package node is the agent that runs on every VPN server. It keeps the
// WireGuard peer set in sync with the control plane, reports health, and runs
// the tunnel-side services (resolver, latency echo, speed test endpoints).
//
// Privacy properties of a node:
//   - It receives device public keys and tunnel addresses, never account data.
//   - It writes no connection logs. The WireGuard endpoint of a connected
//     peer exists only in kernel/process memory while the peer is active
//     (WireGuard needs it to send replies) and is lost on reboot.
//   - Heartbeats carry only aggregate numbers (active peer count, load).
package node

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"slices"
	"strings"
	"time"

	"github.com/vishvananda/netlink"
	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/ipc"
	"golang.zx2c4.com/wireguard/tun"
	"golang.zx2c4.com/wireguard/wgctrl"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/control"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/dnsfilter"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/netutil"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/probe"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

type Config struct {
	ControlURL     string `json:"controlURL"`
	NodeTokenFile  string `json:"nodeTokenFile"`
	PrivateKeyFile string `json:"privateKeyFile"`
	Interface      string `json:"interface"`
	ListenPort     int    `json:"listenPort"`
	Userspace      bool   `json:"userspace"` // wireguard-go instead of the kernel module
	PingPort       int    `json:"pingPort"`
	UpstreamDNS    string `json:"upstreamDNS"` // local recursive resolver, e.g. 127.0.0.1:5335
	TrackerList    string `json:"trackerList"`
	MalwareList    string `json:"malwareList"`
	MaxPeers       int    `json:"maxPeers"`
	CapacityMbps   int    `json:"capacityMbps"`
	CACertFile     string `json:"caCertFile,omitempty"` // for private test PKI only
	// PublicHostname is a dynamic DNS name pointing at this node (home
	// connections). Its current addresses are reported in heartbeats; the
	// control plane applies them only if an operator enabled dynamicAddress.
	PublicHostname string `json:"publicHostname,omitempty"`
	// ForgetAfterSeconds: a peer idle this long has its last endpoint (the
	// client's IP address and port), handshake time and byte counters wiped
	// by removing and re-adding it. Default 300; WireGuard sessions expire
	// after 180 s without traffic, so active clients are never touched.
	ForgetAfterSeconds int `json:"forgetAfterSeconds,omitempty"`
	// LeaseKeys are the control plane's list-signing public keys (base64
	// Ed25519). Required: the node serves a peer set only while it holds a
	// lease for it signed by one of these keys.
	LeaseKeys []string `json:"leaseKeys"`
}

type Agent struct {
	cfg      Config
	token    string
	key      wgtypes.Key
	wg       wgClient
	dev      *device.Device
	uapi     net.Listener
	http     *http.Client
	revision uint64
	lastRx   int64
	lastTx   int64
	// traffic is each peer's byte count and when it last changed; used to
	// tell idle peers from active ones that have not re-handshaken yet.
	traffic map[wgtypes.Key]peerTraffic
	lastAt  time.Time
	v6      bool
	// onlink is the last applied set of directly attached networks.
	onlink     string
	onlinkWarn bool
	// home6 is the last applied set of home IPv6 prefixes (home nodes).
	home6     string
	home6Warn bool
	// Peer lease: the applied peer set's hash and until when (monotonic
	// clock) the node may serve it. Zero leaseUntil: no lease held.
	leaseKeys  []ed25519.PublicKey
	peersHash  string
	leaseUntil time.Time
	now        func() time.Time
}

func LoadOrCreateKey(path string) (wgtypes.Key, error) {
	if b, err := os.ReadFile(path); err == nil {
		return wgtypes.ParseKey(strings.TrimSpace(string(b)))
	}
	k, err := wgtypes.GeneratePrivateKey()
	if err != nil {
		return k, err
	}
	return k, os.WriteFile(path, []byte(k.String()+"\n"), 0o600)
}

func New(cfg Config) (*Agent, error) {
	if cfg.Interface == "" {
		cfg.Interface = "wg0"
	}
	if cfg.ListenPort == 0 {
		cfg.ListenPort = 51820
	}
	if cfg.MaxPeers == 0 {
		cfg.MaxPeers = 500
	}
	if cfg.CapacityMbps == 0 {
		cfg.CapacityMbps = 1000
	}
	tok, err := os.ReadFile(cfg.NodeTokenFile)
	if err != nil {
		return nil, fmt.Errorf("node token: %w", err)
	}
	key, err := LoadOrCreateKey(cfg.PrivateKeyFile)
	if err != nil {
		return nil, fmt.Errorf("private key: %w", err)
	}
	hc, err := httpClient(cfg.CACertFile)
	if err != nil {
		return nil, err
	}
	if len(cfg.LeaseKeys) == 0 {
		return nil, errors.New("leaseKeys: the control plane's list-signing public key is required")
	}
	var lk []ed25519.PublicKey
	for _, s := range cfg.LeaseKeys {
		b, err := base64.StdEncoding.DecodeString(s)
		if err != nil || len(b) != ed25519.PublicKeySize {
			return nil, fmt.Errorf("leaseKeys: %q is not a base64 Ed25519 public key", s)
		}
		lk = append(lk, b)
	}
	return &Agent{cfg: cfg, token: strings.TrimSpace(string(tok)), key: key, http: hc, leaseKeys: lk}, nil
}

func (a *Agent) PublicKey() wgtypes.Key { return a.key.PublicKey() }

// Setup creates and addresses the WireGuard interface and starts the
// tunnel-side services.
func (a *Agent) Setup() error {
	if err := a.ensureInterface(); err != nil {
		return err
	}
	wg, err := wgctrl.New()
	if err != nil {
		return err
	}
	a.wg = wg
	port := a.cfg.ListenPort
	if err := wg.ConfigureDevice(a.cfg.Interface, wgtypes.Config{PrivateKey: &a.key, ListenPort: &port}); err != nil {
		return fmt.Errorf("configure %s: %w", a.cfg.Interface, err)
	}
	link, err := netlink.LinkByName(a.cfg.Interface)
	if err != nil {
		return err
	}
	a.v6 = netutil.IPv6Available()
	addrs := []string{serverlist.GatewayV4 + "/10"}
	for lvl := 0; lvl < 3; lvl++ {
		addrs = append(addrs, serverlist.ResolverV4(lvl)+"/32")
	}
	if a.v6 {
		addrs = append(addrs, serverlist.GatewayV6+"/64")
		for lvl := 0; lvl < 3; lvl++ {
			addrs = append(addrs, serverlist.ResolverV6(lvl)+"/128")
		}
	} else {
		log.Printf("no IPv6 stack on this host: serving IPv4 only")
	}
	for _, s := range addrs {
		ad, _ := netlink.ParseAddr(s)
		if ad.IP.To4() == nil {
			// No duplicate address detection on the tunnel: the addresses
			// are ours by design, and a tentative address cannot be bound
			// (the DNS server would fail to start for a second or two).
			ad.Flags |= unix.IFA_F_NODAD
		}
		if err := netlink.AddrReplace(link, ad); err != nil {
			return fmt.Errorf("address %s: %w", s, err)
		}
	}
	if err := netlink.LinkSetUp(link); err != nil {
		return err
	}
	return a.startServices()
}

func (a *Agent) ensureInterface() error {
	if _, err := netlink.LinkByName(a.cfg.Interface); err == nil {
		return nil
	}
	if !a.cfg.Userspace {
		la := netlink.NewLinkAttrs()
		la.Name = a.cfg.Interface
		if err := netlink.LinkAdd(&netlink.Wireguard{LinkAttrs: la}); err == nil {
			return nil
		}
		log.Printf("kernel WireGuard unavailable, using wireguard-go")
	}
	t, err := tun.CreateTUN(a.cfg.Interface, 1420)
	if err != nil {
		return fmt.Errorf("tun: %w", err)
	}
	a.dev = device.NewDevice(t, conn.NewDefaultBind(), &device.Logger{Verbosef: device.DiscardLogf, Errorf: device.DiscardLogf})
	f, err := ipc.UAPIOpen(a.cfg.Interface)
	if err != nil {
		return err
	}
	a.uapi, err = ipc.UAPIListen(a.cfg.Interface, f)
	if err != nil {
		return err
	}
	go func() {
		for {
			c, err := a.uapi.Accept()
			if err != nil {
				return
			}
			go a.dev.IpcHandle(c)
		}
	}()
	return a.dev.Up()
}

func (a *Agent) startServices() error {
	f := dnsfilter.New(a.cfg.UpstreamDNS)
	for lvl, path := range map[dnsfilter.Level]string{dnsfilter.Trackers: a.cfg.TrackerList, dnsfilter.Malware: a.cfg.MalwareList} {
		if path == "" {
			continue
		}
		fh, err := os.Open(path)
		if err != nil {
			return fmt.Errorf("blocklist: %w", err)
		}
		n, err := f.LoadList(lvl, fh)
		fh.Close()
		if err != nil {
			return err
		}
		log.Printf("blocklist level %d: %d domains", lvl, n)
	}
	listen := func(addr string, lvl dnsfilter.Level) error {
		_, err := f.Serve(addr, lvl)
		return err
	}
	for lvl := 0; lvl < 3; lvl++ {
		if err := listen(net.JoinHostPort(serverlist.ResolverV4(lvl), "53"), dnsfilter.Level(lvl)); err != nil {
			return fmt.Errorf("dns: %w", err)
		}
		if !a.v6 {
			continue
		}
		if err := listen(net.JoinHostPort(serverlist.ResolverV6(lvl), "53"), dnsfilter.Level(lvl)); err != nil {
			return fmt.Errorf("dns: %w", err)
		}
	}
	if err := listen(net.JoinHostPort(serverlist.GatewayV4, "53"), dnsfilter.NoFilter); err != nil {
		return err
	}
	if a.cfg.PingPort > 0 {
		pc, err := net.ListenPacket("udp", fmt.Sprintf(":%d", a.cfg.PingPort))
		if err != nil {
			return fmt.Errorf("ping port: %w", err)
		}
		go probe.EchoServer(pc)
	}
	pc, err := net.ListenPacket("udp", net.JoinHostPort(serverlist.GatewayV4, "7"))
	if err != nil {
		return err
	}
	// Inside the tunnel the source address is authenticated by WireGuard:
	// each client is limited on its own, so a neighbour cannot make its
	// connection checks fail.
	go probe.TunnelEchoServer(pc)
	ln, err := net.Listen("tcp", net.JoinHostPort(serverlist.GatewayV4, "8080"))
	if err != nil {
		return err
	}
	go probe.ServeSpeed(ln)
	return nil
}

// Run loops until ctx ends: peer sync every 10 s, heartbeat every 20 s.
func (a *Agent) Run(ctx context.Context) {
	// Peers left on the interface from before a restart have no lease.
	if err := a.dropAllPeers(); err != nil {
		log.Printf("clear peers from before the restart: %v", err)
	}
	if err := a.Sync(ctx); err != nil {
		log.Printf("sync: %v", err)
	}
	a.Heartbeat(ctx)
	sync, hb := time.NewTicker(10*time.Second), time.NewTicker(20*time.Second)
	forget := time.NewTicker(a.forgetAfter() / 4)
	lease := time.NewTicker(time.Second)
	defer sync.Stop()
	defer hb.Stop()
	defer forget.Stop()
	defer lease.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-lease.C:
			if err := a.checkLease(); err != nil {
				log.Printf("lease: %v", err)
			}
		case <-sync.C:
			if err := a.Sync(ctx); err != nil {
				log.Printf("sync: %v", err)
			}
		case <-hb.C:
			if err := a.Heartbeat(ctx); err != nil {
				log.Printf("heartbeat: %v", err)
			}
		case <-forget.C:
			if err := a.ForgetIdle(); err != nil {
				log.Printf("forget idle peers: %v", err)
			}
		}
	}
}

// wgClient is the part of wgctrl.Client the agent uses (an interface so
// tests can stand in for the kernel).
type wgClient interface {
	Device(name string) (*wgtypes.Device, error)
	ConfigureDevice(name string, cfg wgtypes.Config) error
}

type peerTraffic struct {
	bytes   int64
	changed time.Time
}

func (a *Agent) forgetAfter() time.Duration {
	if a.cfg.ForgetAfterSeconds > 0 {
		return time.Duration(a.cfg.ForgetAfterSeconds) * time.Second
	}
	return 5 * time.Minute
}

// ForgetIdle removes what WireGuard remembers about idle clients: their last
// IP address and port, last handshake time and traffic counters. Without
// this, the kernel keeps each client's last address until the interface goes
// down, giving anyone who takes over the server a list of where every
// recently connected device was.
func (a *Agent) ForgetIdle() error {
	dev, err := a.wg.Device(a.cfg.Interface)
	if err != nil {
		return err
	}
	if a.traffic == nil {
		a.traffic = map[wgtypes.Key]peerTraffic{}
	}
	now := time.Now()
	seen := map[wgtypes.Key]peerTraffic{}
	var remove, readd []wgtypes.PeerConfig
	for _, p := range dev.Peers {
		if p.Endpoint == nil && p.LastHandshakeTime.IsZero() && p.ReceiveBytes == 0 && p.TransmitBytes == 0 {
			continue
		}
		// Only what the client sends counts: the server's own packets to a
		// departed client (handshake retries triggered by TCP retransmits from
		// sites, for instance) keep the transmit counter moving for minutes.
		b := p.ReceiveBytes
		t, ok := a.traffic[p.PublicKey]
		if !ok || t.bytes != b {
			t = peerTraffic{bytes: b, changed: now}
		}
		seen[p.PublicKey] = t
		// Idle means no handshake and nothing received from the client
		// (keepalives included) for the whole period.
		if now.Sub(p.LastHandshakeTime) < a.forgetAfter() || now.Sub(t.changed) < a.forgetAfter() {
			continue
		}
		delete(seen, p.PublicKey)
		remove = append(remove, wgtypes.PeerConfig{PublicKey: p.PublicKey, Remove: true})
		readd = append(readd, wgtypes.PeerConfig{PublicKey: p.PublicKey, ReplaceAllowedIPs: true, AllowedIPs: p.AllowedIPs})
	}
	a.traffic = seen
	if len(remove) == 0 {
		return nil
	}
	if err := a.wg.ConfigureDevice(a.cfg.Interface, wgtypes.Config{Peers: remove}); err != nil {
		return err
	}
	// No log line: on a node with one user it would record when they left.
	return a.wg.ConfigureDevice(a.cfg.Interface, wgtypes.Config{Peers: readd})
}

func (a *Agent) request(ctx context.Context, method, path string, body any) (*http.Response, error) {
	var rd *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = bytes.NewReader(b)
	} else {
		rd = bytes.NewReader(nil)
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(a.cfg.ControlURL, "/")+path, rd)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+a.token)
	req.Header.Set("Content-Type", "application/json")
	return a.http.Do(req)
}

func (a *Agent) dropAllPeers() error {
	a.revision, a.peersHash, a.leaseUntil = 0, "", time.Time{}
	return a.wg.ConfigureDevice(a.cfg.Interface, wgtypes.Config{ReplacePeers: true, Peers: []wgtypes.PeerConfig{}})
}

func (a *Agent) clock() time.Time {
	if a.now != nil {
		return a.now()
	}
	return time.Now()
}

// checkLease removes every peer once the lease has run out. This is what
// bounds revocation when the node cannot hear about it: a node that the
// control plane cannot reach (outage, or someone blocking it to keep a
// revoked device connected) stops serving within one lease length.
func (a *Agent) checkLease() error {
	if a.leaseUntil.IsZero() || !a.clock().After(a.leaseUntil) {
		return nil
	}
	return errors.Join(errors.New("peer lease expired; all peers removed until the control plane renews it"), a.dropAllPeers())
}

// Sync fetches the peer set with a fresh signed lease and applies it as a
// diff, so existing sessions are not interrupted when an unrelated device
// is added or removed. A response without a valid lease changes nothing,
// and the current lease keeps counting down.
func (a *Agent) Sync(ctx context.Context) error {
	// On every sync, lease renewals included: a home's IPv6 prefix can
	// change while the peer set does not.
	defer a.refreshOnLink()
	nb := make([]byte, 32)
	if _, err := rand.Read(nb); err != nil {
		return err
	}
	nonce := base64.RawURLEncoding.EncodeToString(nb)
	// Counted from before the request: the lease cannot outlast its
	// length on this node's clock, however slow the answer.
	sent := a.clock()
	q := "nonce=" + nonce
	if a.peersHash != "" {
		q += fmt.Sprintf("&since=%d", a.revision)
	}
	res, err := a.request(ctx, "GET", "/v1/node/peers?"+q, nil)
	if err != nil {
		return errors.Join(err, a.checkLease())
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusUnauthorized || res.StatusCode == http.StatusForbidden {
		// Disabled by an operator or token revoked: serve nobody. Keeping
		// the last peer set would let a cut-off node go on carrying
		// traffic for as long as it likes.
		return errors.Join(fmt.Errorf("peer feed: HTTP %d, all peers removed", res.StatusCode), a.dropAllPeers())
	}
	if res.StatusCode != 200 {
		return errors.Join(fmt.Errorf("peer feed: HTTP %d", res.StatusCode), a.checkLease())
	}
	var lr control.LeaseResponse
	if err := json.NewDecoder(io.LimitReader(res.Body, 64<<20)).Decode(&lr); err != nil {
		return errors.Join(err, a.checkLease())
	}
	l, err := serverlist.OpenLease(&lr.Lease, a.leaseKeys)
	if err != nil {
		return errors.Join(fmt.Errorf("peer lease refused: %w", err), a.checkLease())
	}
	if l.Nonce != nonce {
		return errors.Join(errors.New("peer lease refused: not issued for this request (replayed?)"), a.checkLease())
	}
	until := sent.Add(time.Duration(l.Seconds) * time.Second)
	feed := lr.Feed
	if feed == nil {
		// Renewal of the set this node already applied.
		if a.peersHash == "" || l.Revision != a.revision || l.PeersHash != a.peersHash {
			a.peersHash = "" // ask for the full set next time
			return errors.Join(errors.New("peer lease refused: it is for another peer set"), a.checkLease())
		}
		a.leaseUntil = until
		return nil
	}
	if l.Revision != feed.Revision || l.PeersHash != control.FeedHash(feed) {
		return errors.Join(errors.New("peer lease refused: it does not match the peer set sent with it"), a.checkLease())
	}
	if err := checkFeed(feed.Peers); err != nil {
		// Keep serving the set applied before; its lease runs out on time.
		return errors.Join(fmt.Errorf("peer set refused: %w", err), a.checkLease())
	}
	dev, err := a.wg.Device(a.cfg.Interface)
	if err != nil {
		return err
	}
	want := map[wgtypes.Key]control.PeerEntry{}
	for _, p := range feed.Peers {
		k, err := wgtypes.ParseKey(p.PublicKey)
		if err != nil {
			continue
		}
		want[k] = p
	}
	var cfgs []wgtypes.PeerConfig
	// The addresses each peer on the device has now. A peer already there
	// is reconfigured when the feed gives it other addresses: checkFeed
	// only sees one feed, so without this a later feed could move a
	// device to a new address and give its old one to another key, and
	// the device would keep both peers listing the old address.
	have := map[wgtypes.Key]string{}
	for _, p := range dev.Peers {
		have[p.PublicKey] = ipsKey(p.AllowedIPs)
		if _, ok := want[p.PublicKey]; !ok {
			cfgs = append(cfgs, wgtypes.PeerConfig{PublicKey: p.PublicKey, Remove: true})
		}
	}
	for k, p := range want {
		var ips []net.IPNet
		for _, s := range []string{p.IPv4, p.IPv6} {
			if pf, err := netip.ParsePrefix(s); err == nil {
				ips = append(ips, net.IPNet{IP: pf.Addr().AsSlice(), Mask: net.CIDRMask(pf.Bits(), pf.Addr().BitLen())})
			}
		}
		if cur, ok := have[k]; ok && cur == ipsKey(ips) {
			continue
		}
		cfgs = append(cfgs, wgtypes.PeerConfig{PublicKey: k, ReplaceAllowedIPs: true, AllowedIPs: ips})
	}
	if len(cfgs) > 0 {
		if err := a.wg.ConfigureDevice(a.cfg.Interface, wgtypes.Config{Peers: cfgs}); err != nil {
			return err
		}
	}
	if err := applyMultihop(feed.Multihop); err != nil {
		log.Printf("multihop: %v", err)
	}
	a.revision, a.peersHash, a.leaseUntil = feed.Revision, l.PeersHash, until
	return nil
}

var (
	tunnelV4 = netip.MustParsePrefix("10.64.0.0/10")
	tunnelV6 = netip.MustParsePrefix("fd68:616c::/64")
	// The node's own tunnel addresses (gateway, resolvers) and the block
	// kept for resolvers are never a device's.
	resolverBlock4 = netip.MustParsePrefix("10.127.255.0/24")
)

func nodeAddr(a netip.Addr) bool {
	if a == tunnelV4.Addr() || a == tunnelV6.Addr() || resolverBlock4.Contains(a) ||
		a == netip.MustParseAddr(serverlist.GatewayV4) || a == netip.MustParseAddr(serverlist.GatewayV6) {
		return true
	}
	for lvl := 0; lvl < 3; lvl++ {
		if a == netip.MustParseAddr(serverlist.ResolverV6(lvl)) {
			return true
		}
	}
	return false
}

// checkFeed refuses a peer set that would let one peer take over another's
// traffic: WireGuard gives an address to the last peer that lists it, so a
// feed (from a compromised control plane, say) listing its own key with a
// victim's address would receive the victim's return traffic. Every device
// has at most one IPv4 /32 and one IPv6 /128, inside the tunnel ranges and
// not one of the node's own; no address or key may appear twice.
// ipsKey is an order-independent form of a peer's allowed addresses.
func ipsKey(ips []net.IPNet) string {
	l := make([]string, 0, len(ips))
	for _, n := range ips {
		a, _ := netip.AddrFromSlice(n.IP)
		ones, _ := n.Mask.Size()
		if a.Is4In6() && ones <= 32 {
			a = a.Unmap()
		}
		l = append(l, netip.PrefixFrom(a, ones).String())
	}
	slices.Sort(l)
	return strings.Join(l, ",")
}

func checkFeed(peers []control.PeerEntry) error {
	keys := map[wgtypes.Key]bool{}
	addrs := map[netip.Addr]bool{}
	for _, p := range peers {
		k, err := wgtypes.ParseKey(p.PublicKey)
		if err != nil {
			continue // skipped when applied, as before
		}
		if keys[k] {
			return fmt.Errorf("key %s listed twice", k)
		}
		keys[k] = true
		for i, s := range []string{p.IPv4, p.IPv6} {
			if s == "" {
				continue
			}
			r := []netip.Prefix{tunnelV4, tunnelV6}[i]
			pf, err := netip.ParsePrefix(s)
			a := pf.Addr()
			if err != nil || a.Zone() != "" || pf.Bits() != a.BitLen() || a.Is4() != r.Addr().Is4() || !r.Contains(a) || nodeAddr(a) {
				return fmt.Errorf("peer %s: %q is not a single device address in %s", k, s, r)
			}
			if addrs[a] {
				return fmt.Errorf("address %s listed twice", a)
			}
			addrs[a] = true
		}
	}
	return nil
}

func (a *Agent) Heartbeat(ctx context.Context) error {
	dev, err := a.wg.Device(a.cfg.Interface)
	if err != nil {
		return err
	}
	active := 0
	var rx, tx int64
	for _, p := range dev.Peers {
		if time.Since(p.LastHandshakeTime) < 3*time.Minute {
			active++
		}
		rx += p.ReceiveBytes
		tx += p.TransmitBytes
	}
	load := active * 100 / a.cfg.MaxPeers
	now := time.Now()
	if !a.lastAt.IsZero() && rx >= a.lastRx && tx >= a.lastTx {
		mbps := float64((rx-a.lastRx)+(tx-a.lastTx)) * 8 / now.Sub(a.lastAt).Seconds() / 1e6
		if bw := int(mbps * 100 / float64(a.cfg.CapacityMbps)); bw > load {
			load = bw
		}
	}
	a.lastRx, a.lastTx, a.lastAt = rx, tx, now
	if load > 100 {
		load = 100
	}
	hb := control.Heartbeat{PublicKey: a.key.PublicKey().String(), Peers: active, Load: load, Healthy: true}
	if a.cfg.PublicHostname != "" {
		rctx, cancel := context.WithTimeout(ctx, 5*time.Second)
		ips, err := net.DefaultResolver.LookupNetIP(rctx, "ip", a.cfg.PublicHostname)
		cancel()
		for _, ip := range ips {
			if ip.Is4() && hb.IPv4 == "" {
				hb.IPv4 = ip.String()
			} else if ip.Is6() && !ip.Is4In6() && hb.IPv6 == "" {
				hb.IPv6 = ip.String()
			}
		}
		if err != nil {
			log.Printf("resolve %s: %v", a.cfg.PublicHostname, err)
		}
	}
	res, err := a.request(ctx, "POST", "/v1/node/heartbeat", hb)
	if err != nil {
		return err
	}
	res.Body.Close()
	if res.StatusCode != 204 {
		return fmt.Errorf("heartbeat: HTTP %d", res.StatusCode)
	}
	return nil
}

// onLinkPrefixes returns the networks reachable without a router, other
// than the tunnel's own: a home LAN's global IPv6 prefix, a provider's shared
// subnet. Tunnel clients must not be forwarded to them (the firewall drops
// them by these sets); they would otherwise reach the operator's printer or
// NAS, or the provider's other customers, past any router firewall.
func onLinkPrefixes(routes []netlink.Route, linkName func(int) string, tunnel string) (v4, v6 []string) {
	seen := map[string]bool{}
	for _, r := range routes {
		if r.Gw != nil || r.Dst == nil || r.Dst.IP.IsLinkLocalUnicast() || r.Dst.IP.IsMulticast() || r.Dst.IP.IsLoopback() {
			continue
		}
		if n := linkName(r.LinkIndex); n == tunnel || n == "lo" || n == "" {
			continue
		}
		if ones, _ := r.Dst.Mask.Size(); ones == 0 {
			continue // a default route is not "on-link" in this sense
		}
		p := r.Dst.String()
		if seen[p] {
			continue
		}
		seen[p] = true
		if r.Dst.IP.To4() != nil {
			v4 = append(v4, p)
		} else {
			v6 = append(v6, p)
		}
	}
	slices.Sort(v4)
	slices.Sort(v6)
	return v4, v6
}

// refreshOnLink updates the firewall's onlink4/onlink6 sets (created by
// provision-node.sh) when the attached networks change.
func (a *Agent) refreshOnLink() {
	routes, err := netlink.RouteListFiltered(netlink.FAMILY_ALL, &netlink.Route{Table: unix.RT_TABLE_MAIN}, netlink.RT_FILTER_TABLE)
	if err != nil {
		return
	}
	names := map[int]string{}
	name := func(i int) string {
		if n, ok := names[i]; ok {
			return n
		}
		l, err := netlink.LinkByIndex(i)
		if err != nil {
			return ""
		}
		names[i] = l.Attrs().Name
		return names[i]
	}
	v4, v6 := onLinkPrefixes(routes, name, a.cfg.Interface)
	var b strings.Builder
	b.WriteString("flush set inet halyard_node onlink4\nflush set inet halyard_node onlink6\n")
	if len(v4) > 0 {
		fmt.Fprintf(&b, "add element inet halyard_node onlink4 { %s }\n", strings.Join(v4, ", "))
	}
	if len(v6) > 0 {
		fmt.Fprintf(&b, "add element inet halyard_node onlink6 { %s }\n", strings.Join(v6, ", "))
	}
	if b.String() != a.onlink {
		if err := runNft(b.String()); err != nil {
			if !a.onlinkWarn { // without provision-node.sh's table (tests, custom setups)
				log.Printf("on-link protection not applied (no halyard_node firewall table?): %v", err)
				a.onlinkWarn = true
			}
		} else {
			a.onlink = b.String()
			log.Printf("blocking tunnel access to %d directly attached network(s)", len(v4)+len(v6))
		}
	}
	if a.cfg.PublicHostname != "" {
		a.refreshHome6()
	}
}

// homePrefixLen is the size of the IPv6 prefix a home connection is
// assumed to be delegated (the common size; a /64 or /60 is inside it).
const homePrefixLen = 56

// homePrefixes6 returns the /56 around each global IPv6 address of the
// host. On a home connection that is the delegated prefix: the router's own
// addresses and the home's other networks, which are not "on-link" (they
// are reached through the router) but must not be reachable from the tunnel
// any more than the LAN is.
func homePrefixes6(addrs []netip.Addr) []string {
	var out []string
	for _, a := range addrs {
		if !a.Is6() || a.Is4In6() || !a.IsGlobalUnicast() || a.IsPrivate() {
			continue // unique-local (fc00::/7) is dropped by the firewall already
		}
		p, _ := a.Prefix(homePrefixLen)
		if s := p.String(); !slices.Contains(out, s) {
			out = append(out, s)
		}
	}
	slices.Sort(out)
	return out
}

// refreshHome6 keeps the firewall's home6 set (created by provision-node.sh
// on home servers) in step with the host's global IPv6 addresses, so an
// ISP's prefix change is followed within one sync.
func (a *Agent) refreshHome6() {
	list, err := netlink.AddrList(nil, netlink.FAMILY_V6)
	if err != nil {
		return
	}
	var addrs []netip.Addr
	for _, ad := range list {
		if l, err := netlink.LinkByIndex(ad.LinkIndex); err == nil && l.Attrs().Name == a.cfg.Interface {
			continue
		}
		if ip, ok := netip.AddrFromSlice(ad.IP); ok {
			addrs = append(addrs, ip)
		}
	}
	p := homePrefixes6(addrs)
	script := "flush set inet halyard_node home6\n"
	if len(p) > 0 {
		script += fmt.Sprintf("add element inet halyard_node home6 { %s }\n", strings.Join(p, ", "))
	}
	if script == a.home6 {
		return
	}
	if err := runNft(script); err != nil {
		if !a.home6Warn {
			log.Printf("home IPv6 prefix protection not applied (firewall from an older provision-node.sh?): %v", err)
			a.home6Warn = true
		}
		return
	}
	a.home6 = script
	log.Printf("blocking tunnel access to %d home IPv6 prefix(es)", len(p))
}

// runNft applies an nft script (a variable so tests can stand in for it).
var runNft = func(script string) error {
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(script)
	if out, err := cmd.CombinedOutput(); err != nil {
		return errors.New(strings.TrimSpace(string(out)))
	}
	return nil
}

// applyMultihop forwards UDP arriving on each exit's multihop port to that
// exit server. The entry server sees only encrypted packets addressed to
// the exit; the exit sees the entry's address, not the user's.
func applyMultihop(routes []control.MultihopRoute) error {
	var pre, post strings.Builder
	for _, r := range routes {
		if net.ParseIP(r.IPv4).To4() == nil || r.Port <= 0 || r.ExitPort <= 0 {
			continue
		}
		fmt.Fprintf(&pre, "udp dport %d dnat to %s:%d\n\t\t", r.Port, r.IPv4, r.ExitPort)
		fmt.Fprintf(&post, "ip daddr %s udp dport %d masquerade\n\t\t", r.IPv4, r.ExitPort)
	}
	rules := fmt.Sprintf(`table ip halyard_multihop
delete table ip halyard_multihop
table ip halyard_multihop {
	chain prerouting {
		type nat hook prerouting priority -100;
		%s
	}
	chain postrouting {
		type nat hook postrouting priority 100;
		%s
	}
}
`, pre.String(), post.String())
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(rules)
	if out, err := cmd.CombinedOutput(); err != nil {
		return errors.New(strings.TrimSpace(string(out)))
	}
	return nil
}

// Close takes the WireGuard interface down. A node whose agent stopped must
// stop serving: it would otherwise keep accepting device keys that have been
// revoked since, and clients would not fail over to a managed server.
// (After a crash, the systemd unit's ExecStopPost removes the link.)
func (a *Agent) Close() {
	if l, err := netlink.LinkByName(a.cfg.Interface); err == nil && a.dev == nil {
		netlink.LinkDel(l)
	}
	exec.Command("nft", "delete", "table", "ip", "halyard_multihop").Run()
	if a.uapi != nil {
		a.uapi.Close()
	}
	if a.dev != nil {
		a.dev.Close()
	}
}
