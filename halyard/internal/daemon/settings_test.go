package daemon

import "testing"

// Split tunnelling must not be a way to switch the tunnel off or to send
// the tunnel's DNS outside it.
func TestExcludeLimits(t *testing.T) {
	for _, tc := range []struct {
		r  string
		ok bool
	}{
		{"192.168.50.0/24", true},
		{"2001:db8:5::/48", true},
		{"0.0.0.0/0", false},
		{"0.0.0.0/1", false},
		{"128.0.0.0/1", false},
		{"::/0", false},
		{"2000::/3", false},
		{"10.0.0.0/8", false},      // contains the tunnel resolver 10.127.255.x
		{"10.127.255.0/24", false}, // the resolver itself
		{"fd68:616c::/64", false},  // tunnel IPv6
		{"fd00::/8", false},        // too wide and overlapping
		{"172.16.0.0/12", true},
	} {
		s := defaultSettings()
		s.Exclude = []string{tc.r}
		if err := s.validate(); (err == nil) != tc.ok {
			t.Errorf("%s: err=%v, want ok=%v", tc.r, err, tc.ok)
		}
	}
}
