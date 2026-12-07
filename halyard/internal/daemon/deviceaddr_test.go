package daemon

import (
	"context"
	"strings"
	"testing"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

// Device addresses come from the control plane. Only a single address in
// the tunnel's own ranges is put on the interface.
func TestDeviceAddressChecked(t *testing.T) {
	for _, ok := range []string{"10.64.0.2/32", "10.127.254.254/32", "fd68:616c::2/128", "fd68:616c::3:ffff/128"} {
		if _, err := checkDeviceAddr(ok); err != nil {
			t.Errorf("%s refused: %v", ok, err)
		}
	}
	for _, bad := range []string{
		"192.168.1.10/24", "192.168.1.10/32", "10.64.0.2/24", "10.64.0.0/10", "0.0.0.0/0", "8.8.8.8/32",
		"10.64.0.1/32", "10.127.255.1/32", "fd68:616c::1/128", "fd68:616c::53:2/128", "fd68:616c::2/64",
		"2001:db8::1/128", "fe80::1/128", "::ffff:10.64.0.2/128", "", "10.64.0.2",
	} {
		if _, err := checkDeviceAddr(bad); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}

// A connection with a device address outside the tunnel ranges stops
// before any tunnel is configured.
func TestConnectRefusesForeignDeviceAddress(t *testing.T) {
	b := &recBackend{}
	d := newRecDaemon(t, b)
	d.meas, d.failures = map[string]measurement{}, map[string]int{}
	d.settings.KillSwitch = "off"
	d.p.Addresses = []string{"192.168.1.10/24", "fd68:616c::2/128"}
	s := probeServer("de-fra-001", "DE", "192.0.2.1")
	d.list = &serverlist.List{Servers: []serverlist.Server{s}}
	key, _ := wgtypes.GeneratePrivateKey()
	err := d.connectCandidates(context.Background(), key, "de-fra-001")
	if err == nil || !strings.Contains(err.Error(), "refused") {
		t.Fatalf("connect with a LAN /24 device address: %v", err)
	}
	for _, c := range b.calls {
		if c == "up" {
			t.Fatal("tunnel brought up with a foreign device address")
		}
	}
}
