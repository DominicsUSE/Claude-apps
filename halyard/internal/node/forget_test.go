//go:build linux

package node

import (
	"net"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

// fakeWG keeps one device's peers the way the kernel reports them.
type fakeWG struct{ peers []wgtypes.Peer }

func (f *fakeWG) Device(string) (*wgtypes.Device, error) {
	return &wgtypes.Device{Peers: append([]wgtypes.Peer(nil), f.peers...)}, nil
}

func (f *fakeWG) ConfigureDevice(_ string, c wgtypes.Config) error {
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
