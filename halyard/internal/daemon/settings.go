package daemon

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
)

// Settings hold user preferences. No secrets, no browsing data. Every field
// is something the user can see and change in the app.
type Settings struct {
	// KillSwitch: "on" blocks traffic outside the tunnel while connected and
	// while reconnecting or switching servers; "always" also blocks when the
	// user disconnects or the app is closed, until it is turned off.
	KillSwitch    string `json:"killSwitch"`
	AllowLAN      bool   `json:"allowLAN"`
	DNSBlocking   int    `json:"dnsBlocking"` // 0 none, 1 ads+trackers, 2 ads+trackers+malware
	AutoConnect   bool   `json:"autoConnect"` // when the app/daemon starts
	AutoReconnect bool   `json:"autoReconnect"`
	// AutoConnectUntrusted connects automatically on any Wi-Fi network not in
	// the trusted list. Networks are stored only as salted hashes.
	AutoConnectUntrusted bool     `json:"autoConnectUntrusted"`
	TrustedNetworks      []string `json:"trustedNetworks"` // salted SHA-256 of SSIDs
	KeyRotationDays      int      `json:"keyRotationDays"`
	Multihop             bool     `json:"multihop"`
	MultihopEntry        string   `json:"multihopEntry"` // server id, "" = automatic
	Exclude              []string `json:"exclude"`       // split tunnelling by destination (Linux)
	Favorites            []string `json:"favorites"`     // server ids or country codes
	Recents              []string `json:"recents"`       // last 5 server ids
	// NoRecents keeps no list of recently used servers on disk.
	NoRecents     bool   `json:"noRecents"`
	Notifications bool   `json:"notifications"`
	Theme         string `json:"theme"` // "system" | "light" | "dark"
	// Diagnostics is optional and off by default. When on, the only thing it
	// enables is keeping the last 200 daemon log lines in memory so the user
	// can copy them into a support request themselves. Nothing is sent anywhere.
	Diagnostics bool `json:"diagnostics"`
	// LockProtection makes every change that weakens protection need an
	// administrator (root, or an elevated process on Windows): turning the
	// kill switch down, allowing the LAN, adding excluded ranges or trusted
	// networks, lowering DNS filtering, turning auto-connect or multihop off,
	// importing or connecting to a custom config, disconnecting (unless the
	// kill switch is "always"), logging in, creating an account, logging out,
	// revoking devices, and turning this lock off. Off by default so the
	// unelevated desktop app keeps working as before. (On Windows importing a
	// custom config needs an administrator even with the lock off.)
	LockProtection bool `json:"lockProtection"`
}

var killLevel = map[string]int{"off": 0, "on": 1, "always": 2}

// weakens lists the protections that going from old to s would lower.
func weakens(old, s Settings) []string {
	var w []string
	if killLevel[s.KillSwitch] < killLevel[old.KillSwitch] {
		w = append(w, "kill switch")
	}
	if s.AllowLAN && !old.AllowLAN {
		w = append(w, "local network access")
	}
	for _, e := range s.Exclude {
		if !slices.Contains(old.Exclude, e) {
			w = append(w, "excluded ranges")
			break
		}
	}
	for _, n := range s.TrustedNetworks {
		if !slices.Contains(old.TrustedNetworks, n) {
			w = append(w, "trusted networks")
			break
		}
	}
	if s.DNSBlocking < old.DNSBlocking {
		w = append(w, "DNS filtering")
	}
	if (old.AutoConnect && !s.AutoConnect) || (old.AutoConnectUntrusted && !s.AutoConnectUntrusted) {
		w = append(w, "auto-connect")
	}
	if old.AutoReconnect && !s.AutoReconnect {
		w = append(w, "auto-reconnect")
	}
	if old.Multihop && !s.Multihop {
		w = append(w, "multihop")
	}
	if old.LockProtection && !s.LockProtection {
		w = append(w, "protection lock")
	}
	return w
}

func defaultSettings() Settings {
	return Settings{KillSwitch: "on", AutoReconnect: true, KeyRotationDays: 7, Notifications: true, Theme: "system"}
}

func (s *Settings) validate() error {
	if !slices.Contains([]string{"off", "on", "always"}, s.KillSwitch) {
		return errors.New("killSwitch must be off, on or always")
	}
	if s.DNSBlocking < 0 || s.DNSBlocking > 2 {
		return errors.New("dnsBlocking must be 0, 1 or 2")
	}
	if s.KeyRotationDays < 1 || s.KeyRotationDays > 90 {
		return errors.New("keyRotationDays must be 1-90")
	}
	if !slices.Contains([]string{"system", "light", "dark"}, s.Theme) {
		return errors.New("invalid theme")
	}
	for _, e := range s.Exclude {
		p, err := netip.ParsePrefix(e)
		if err != nil {
			return fmt.Errorf("invalid excluded range %q", e)
		}
		if err := checkExclude(p); err != nil {
			return err
		}
	}
	if len(s.Favorites) > 200 || len(s.TrustedNetworks) > 100 || len(s.Exclude) > 100 {
		return errors.New("too many entries")
	}
	return nil
}

// tunnelRanges hold the tunnel's own addresses, gateway and resolvers:
// routing them outside the tunnel would send DNS queries to the local
// network in the clear.
var tunnelRanges = []netip.Prefix{netip.MustParsePrefix("10.64.0.0/10"), netip.MustParsePrefix("fd68:616c::/64")}

// checkExclude refuses ranges so wide that "split tunnelling" would turn
// the tunnel off (0.0.0.0/0, or 0.0.0.0/1 plus 128.0.0.0/1), and any range
// that overlaps the tunnel's own addresses.
func checkExclude(p netip.Prefix) error {
	if min := map[bool]int{true: 8, false: 16}[p.Addr().Is4()]; p.Bits() < min {
		return fmt.Errorf("excluded range %s is too wide (at most /%d)", p, min)
	}
	for _, t := range tunnelRanges {
		if t.Overlaps(p) {
			return fmt.Errorf("excluded range %s overlaps the tunnel's own addresses (%s)", p, t)
		}
	}
	return nil
}

func loadJSON(path string, v any) error {
	b, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	return json.Unmarshal(b, v)
}

func saveJSON(path string, v any) error {
	b, err := json.MarshalIndent(v, "", "  ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// networkHash hides SSIDs: a salt generated on this machine means the hash
// cannot be matched against a list of known network names elsewhere.
func networkHash(stateDir, ssid string) string {
	saltPath := filepath.Join(stateDir, "network-salt")
	salt, err := os.ReadFile(saltPath)
	if err != nil || len(salt) != 32 {
		salt = make([]byte, 32)
		rand.Read(salt)
		os.WriteFile(saltPath, salt, 0o600)
	}
	h := sha256.Sum256(append(salt, []byte(ssid)...))
	return hex.EncodeToString(h[:16])
}
