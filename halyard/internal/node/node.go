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
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/vishvananda/netlink"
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
}

type Agent struct {
	cfg      Config
	token    string
	key      wgtypes.Key
	wg       *wgctrl.Client
	dev      *device.Device
	uapi     net.Listener
	http     *http.Client
	revision uint64
	lastRx   int64
	lastTx   int64
	lastAt   time.Time
	v6       bool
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
	return &Agent{cfg: cfg, token: strings.TrimSpace(string(tok)), key: key, http: hc}, nil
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
	go probe.EchoServer(pc)
	ln, err := net.Listen("tcp", net.JoinHostPort(serverlist.GatewayV4, "8080"))
	if err != nil {
		return err
	}
	go (&http.Server{Handler: probe.SpeedHandler(), ReadHeaderTimeout: 10 * time.Second}).Serve(ln)
	return nil
}

// Run loops until ctx ends: peer sync every 10 s, heartbeat every 20 s.
func (a *Agent) Run(ctx context.Context) {
	a.Sync(ctx)
	a.Heartbeat(ctx)
	sync, hb := time.NewTicker(10*time.Second), time.NewTicker(20*time.Second)
	defer sync.Stop()
	defer hb.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-sync.C:
			if err := a.Sync(ctx); err != nil {
				log.Printf("sync: %v", err)
			}
		case <-hb.C:
			if err := a.Heartbeat(ctx); err != nil {
				log.Printf("heartbeat: %v", err)
			}
		}
	}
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

// Sync applies the control plane's peer set as a diff, so existing sessions
// are not interrupted when an unrelated device is added or removed.
func (a *Agent) Sync(ctx context.Context) error {
	res, err := a.request(ctx, "GET", fmt.Sprintf("/v1/node/peers?since=%d", a.revision), nil)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusNotModified {
		return nil
	}
	if res.StatusCode != 200 {
		return fmt.Errorf("peer feed: HTTP %d", res.StatusCode)
	}
	var feed control.PeerFeed
	if err := json.NewDecoder(res.Body).Decode(&feed); err != nil {
		return err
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
	have := map[wgtypes.Key]bool{}
	for _, p := range dev.Peers {
		have[p.PublicKey] = true
		if _, ok := want[p.PublicKey]; !ok {
			cfgs = append(cfgs, wgtypes.PeerConfig{PublicKey: p.PublicKey, Remove: true})
		}
	}
	for k, p := range want {
		if have[k] {
			continue
		}
		var ips []net.IPNet
		for _, s := range []string{p.IPv4, p.IPv6} {
			if pf, err := netip.ParsePrefix(s); err == nil {
				ips = append(ips, net.IPNet{IP: pf.Addr().AsSlice(), Mask: net.CIDRMask(pf.Bits(), pf.Addr().BitLen())})
			}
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
	a.revision = feed.Revision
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
