package daemon

import (
	"context"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

// The support bundle keeps what helps diagnose a problem and drops what
// identifies the device or its networks.
func TestDiagnosticsRedacted(t *testing.T) {
	st := diagnosticStatus(Status{State: "connected", DevicePublic: "devkey=", TunnelAddrs: []string{"10.64.0.7/32"}, ExpectedExitIP: "203.0.113.9", Version: "1"})
	s := diagnosticSettings(Settings{KillSwitch: "on", Exclude: []string{"192.168.50.0/24"}, TrustedNetworks: []string{"abc"}, Favorites: []string{"lt"}, Recents: []string{"lt-vno-001"}})
	all := strings.Join(append(append(append(st.TunnelAddrs, st.ExpectedExitIP, st.DevicePublic), s.Exclude...), append(s.TrustedNetworks, append(s.Favorites, s.Recents...)...)...), " ")
	for _, leak := range []string{"10.64.0.7", "203.0.113.9", "devkey", "192.168.50", "abc", "lt-vno-001"} {
		if strings.Contains(all, leak) {
			t.Errorf("diagnostics contain %q", leak)
		}
	}
	if st.State != "connected" || s.KillSwitch != "on" || s.Exclude[0] != "(1 entries removed)" {
		t.Errorf("useful fields lost: %+v %+v", st, s)
	}
	now := time.Now()
	st = diagnosticStatus(Status{Server: &ServerView{}, Entry: &ServerView{}, ConnectedAt: &now})
	if st.Server != nil || st.Entry != nil || st.ConnectedAt != nil {
		t.Errorf("diagnostics keep which servers were used and when: %+v", st)
	}
}

// A failed key rotation's error quotes the request URL, which contains the
// device's public key, and the network error names local and remote
// addresses. Neither reaches the diagnostic log.
func TestDiagnosticLogRedactsControlPlaneErrors(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := ln.Addr().String()
	ln.Close() // nothing listens: the PUT fails with a *url.Error

	d := newRecDaemon(t, &recBackend{})
	d.settings.Diagnostics = true
	d.opts.ControlURL = "http://" + addr
	d.http = &http.Client{Timeout: 2 * time.Second}
	key, _ := wgtypes.GeneratePrivateKey()
	for k, v := range map[string]string{"account": "1234567890123456", "device": key.String()} {
		if err := d.keys.Put(k, []byte(v)); err != nil {
			t.Skipf("key store not usable by this account: %v", err)
		}
		if got, err := d.keys.Get(k); err != nil || string(got) != v {
			t.Skipf("key store not usable by this account: %v", err)
		}
	}
	err = d.ensureDevice(context.Background(), true)
	if err == nil || !strings.Contains(err.Error(), "rotate key") {
		t.Fatalf("rotation did not fail as expected: %v", err)
	}
	d.logf("connect failed: %v", err)
	d.logf("dial udp [2001:db8:1234::42]:51820 from 2001:db8:1234::7: %v", "x")
	pub := key.PublicKey().String()
	logs := strings.Join(d.Logs(), "\n")
	for _, leak := range []string{pub, urlKey(pub), pub[:20], addr, "127.0.0.1", "2001:db8:1234", "http://"} {
		if strings.Contains(logs, leak) {
			t.Errorf("log contains %q:\n%s", leak, logs)
		}
	}
	if !strings.Contains(logs, "rotate key") || !strings.Contains(logs, "connection refused") {
		t.Errorf("useful context lost:\n%s", logs)
	}
}

func TestRedactLogKeepsHarmlessText(t *testing.T) {
	for _, s := range []string{"12:30:45 server de-fra-001 failed: handshake timeout", "version 1.2.3", "server list changed; retrying"} {
		if got := redactLog(s); got != s {
			t.Errorf("redactLog(%q) = %q", s, got)
		}
	}
	if got := redactLog("to 203.0.113.9:51820 and 10.64.0.7/32 and fe80::1%eth0"); got != "to (address) and (address)/32 and (address)" {
		t.Errorf("addresses left: %q", got)
	}
}

// Address and key spellings the first version missed (red team H-6).
func TestRedactLogOtherSpellings(t *testing.T) {
	for in, want := range map[string]string{
		"server:203.0.113.7":           "server:(address)",
		"via:2001:db8::1":              "via:(address)",
		"addr 2001:db8:abcd:12::":      "addr (address)",
		"prefix 2001:db8:abcd::/48":    "prefix (address)/48",
		"endpoint [2001:db8::1]:51820": "endpoint [(address)]:51820",
		"fe80::1%eth0.100":             "(address)",
		"hexkey 8f2a1c0d9e3b4a5f6c7d8e9fa0b1c2d3e4f5061728394a5b6c7d8e9fa0b1c2d3": "hexkey (key)",
		"key BwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyAhIiMkJSY":                         "key (key)",
		"urlsafe yMnKy8zNzs_Q0dLT1NXW19jZ2tvc3d7f4OHi4-Tl5uc=":                    "urlsafe (key)",
		"open /var/lib/halyard/secrets/device_private_key failed":                 "open /var/lib/halyard/secrets/device_private_key failed",
	} {
		if got := redactLog(in); got != want {
			t.Errorf("redactLog(%q) = %q, want %q", in, got, want)
		}
	}
}
