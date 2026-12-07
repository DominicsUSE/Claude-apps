package daemon

import (
	"strings"
	"testing"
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
}
