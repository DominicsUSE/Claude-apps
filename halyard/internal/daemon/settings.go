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
		if _, err := netip.ParsePrefix(e); err != nil {
			return fmt.Errorf("invalid excluded range %q", e)
		}
	}
	if len(s.Favorites) > 200 || len(s.TrustedNetworks) > 100 || len(s.Exclude) > 100 {
		return errors.New("too many entries")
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
