//go:build linux

package node

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/vishvananda/netlink"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

// fakeWG keeps one device's peers the way the kernel reports them.
type fakeWG struct{ peers []wgtypes.Peer }

func (f *fakeWG) Device(string) (*wgtypes.Device, error) {
	return &wgtypes.Device{Peers: append([]wgtypes.Peer(nil), f.peers...)}, nil
}

func (f *fakeWG) ConfigureDevice(_ string, c wgtypes.Config) error {
	if c.ReplacePeers {
		f.peers = nil
	}
	for _, pc := range c.Peers {
		for i, p := range f.peers {
			if p.PublicKey == pc.PublicKey {
				f.peers = append(f.peers[:i], f.peers[i+1:]...)
				break
			}
		}
		if !pc.Remove {
			f.peers = append(f.peers, wgtypes.Peer{PublicKey: pc.PublicKey, AllowedIPs: pc.AllowedIPs})
		}
	}
	return nil
}

func TestForgetIdle(t *testing.T) {
	key, _ := wgtypes.GeneratePrivateKey()
	busy, _ := wgtypes.GeneratePrivateKey()
	ips := []net.IPNet{{IP: net.IPv4(10, 64, 0, 2), Mask: net.CIDRMask(32, 32)}}
	ep := &net.UDPAddr{IP: net.IPv4(198, 51, 100, 7), Port: 40000}
	f := &fakeWG{peers: []wgtypes.Peer{
		{PublicKey: key.PublicKey(), Endpoint: ep, AllowedIPs: ips, LastHandshakeTime: time.Now().Add(-10 * time.Minute), ReceiveBytes: 500},
		{PublicKey: busy.PublicKey(), Endpoint: ep, AllowedIPs: ips, LastHandshakeTime: time.Now().Add(-10 * time.Minute), ReceiveBytes: 500},
	}}
	a := &Agent{cfg: Config{ForgetAfterSeconds: 1}, wg: f}

	// First sighting: the traffic counter has only just been seen, so no peer
	// has been idle for the whole period yet.
	if err := a.ForgetIdle(); err != nil {
		t.Fatal(err)
	}
	if f.peers[0].Endpoint == nil {
		t.Fatal("forgot a peer on first sighting")
	}
	time.Sleep(1100 * time.Millisecond)
	f.peers[1].ReceiveBytes += 32   // a keepalive arrived
	f.peers[0].TransmitBytes += 148 // the server retrying a handshake: not client activity
	if err := a.ForgetIdle(); err != nil {
		t.Fatal(err)
	}
	for _, p := range f.peers {
		switch p.PublicKey {
		case key.PublicKey():
			if p.Endpoint != nil || !p.LastHandshakeTime.IsZero() || p.ReceiveBytes != 0 {
				t.Errorf("idle peer still remembered: %+v", p)
			}
			if len(p.AllowedIPs) != 1 {
				t.Errorf("idle peer lost its tunnel address: %+v", p)
			}
		case busy.PublicKey():
			if p.Endpoint == nil {
				t.Error("forgot a peer that is still sending traffic")
			}
		}
	}
	if len(f.peers) != 2 {
		t.Fatalf("peers: %d, want 2", len(f.peers))
	}
}

func TestOnLinkPrefixes(t *testing.T) {
	cidr := func(s string) *net.IPNet { _, n, _ := net.ParseCIDR(s); return n }
	names := map[int]string{1: "lo", 2: "eth0", 3: "wg0"}
	routes := []netlink.Route{
		{LinkIndex: 2, Dst: cidr("192.168.1.0/24")},                              // home LAN
		{LinkIndex: 2, Dst: cidr("2001:db8:1234:5600::/64")},                     // home LAN, global IPv6
		{LinkIndex: 2, Dst: cidr("0.0.0.0/0"), Gw: net.ParseIP("192.168.1.1")},   // default route
		{LinkIndex: 2, Dst: cidr("10.9.0.0/16"), Gw: net.ParseIP("192.168.1.1")}, // via a router
		{LinkIndex: 2, Dst: cidr("fe80::/64")},                                   // link-local
		{LinkIndex: 3, Dst: cidr("10.64.0.0/10")},                                // the tunnel itself
		{LinkIndex: 1, Dst: cidr("127.0.0.0/8")},
		{LinkIndex: 2, Dst: cidr("192.168.1.0/24")}, // duplicate
	}
	v4, v6 := onLinkPrefixes(routes, func(i int) string { return names[i] }, "wg0")
	if len(v4) != 1 || v4[0] != "192.168.1.0/24" || len(v6) != 1 || v6[0] != "2001:db8:1234:5600::/64" {
		t.Fatalf("v4 %v v6 %v", v4, v6)
	}
}

// A node an operator disabled, or whose token was revoked, stops serving
// every client instead of keeping its last peer set.
func TestSyncDropsPeersWhenCutOff(t *testing.T) {
	for _, code := range []int{http.StatusForbidden, http.StatusUnauthorized} {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(code) }))
		k, _ := wgtypes.GeneratePrivateKey()
		f := &fakeWG{peers: []wgtypes.Peer{{PublicKey: k.PublicKey()}}}
		a := &Agent{cfg: Config{ControlURL: srv.URL}, wg: f, http: srv.Client(), revision: 7}
		if err := a.Sync(context.Background()); err == nil {
			t.Errorf("HTTP %d: no error", code)
		}
		if len(f.peers) != 0 || a.revision != 0 {
			t.Errorf("HTTP %d: peers kept: %d", code, len(f.peers))
		}
		srv.Close()
	}
	// A plain outage (500) keeps them while the lease lasts: availability
	// while the control plane restarts. (lease_test.go covers expiry.)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(500) }))
	defer srv.Close()
	k, _ := wgtypes.GeneratePrivateKey()
	f := &fakeWG{peers: []wgtypes.Peer{{PublicKey: k.PublicKey()}}}
	a := &Agent{cfg: Config{ControlURL: srv.URL}, wg: f, http: srv.Client(), peersHash: "x", leaseUntil: time.Now().Add(time.Minute)}
	a.Sync(context.Background())
	if len(f.peers) != 1 {
		t.Error("outage removed peers")
	}
}
