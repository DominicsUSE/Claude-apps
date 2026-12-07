package daemon

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

// With the protection lock on, a non-administrator cannot weaken
// protection through the IPC API; an administrator can; strengthening is
// always allowed.
func TestProtectionLock(t *testing.T) {
	b := &recBackend{}
	d := newRecDaemon(t, b)
	d.settings.KillSwitch = "always"
	d.settings.LockProtection = true
	h := d.Handler()
	put := func(admin bool, s Settings) int {
		j, _ := json.Marshal(s)
		r := httptest.NewRequest("PUT", "/v1/settings", bytes.NewReader(j)).WithContext(WithPeer(context.Background(), admin))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code
	}
	base := d.Settings()
	for name, change := range map[string]func(*Settings){
		"kill switch down": func(s *Settings) { s.KillSwitch = "on" },
		"allow LAN":        func(s *Settings) { s.AllowLAN = true },
		"exclude":          func(s *Settings) { s.Exclude = []string{"192.0.2.0/24"} },
		"trusted network":  func(s *Settings) { s.TrustedNetworks = []string{"abc"} },
		"unlock":           func(s *Settings) { s.LockProtection = false },
	} {
		s := base
		change(&s)
		if c := put(false, s); c != http.StatusForbidden {
			t.Errorf("%s by a normal user: %d", name, c)
		}
		if d.Settings().KillSwitch != "always" || !d.Settings().LockProtection || d.Settings().AllowLAN {
			t.Fatalf("%s: settings changed anyway", name)
		}
	}
	s := base
	s.Theme = "dark" // harmless
	if c := put(false, s); c != 200 {
		t.Fatalf("harmless change refused: %d", c)
	}
	r := httptest.NewRequest("POST", "/v1/custom", bytes.NewReader([]byte(`{"Config":"x"}`))).WithContext(WithPeer(context.Background(), false))
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatalf("custom import by a normal user: %d", w.Code)
	}
	s = d.Settings()
	s.KillSwitch = "on"
	if c := put(true, s); c != 200 {
		t.Fatalf("administrator refused: %d", c)
	}
}

// With the lock on, every IPC route that lowers protection, or changes whose
// account and devices this machine uses, is refused to a non-administrator
// (any interactive user on Windows can open the pipe).
func TestProtectionLockCoversEveryRoute(t *testing.T) {
	b := &recBackend{}
	d := newRecDaemon(t, b)
	d.settings.KillSwitch = "on"
	d.settings.DNSBlocking = 2
	d.settings.AutoConnect = true
	d.settings.Multihop = true
	d.settings.LockProtection = true
	h := d.Handler()
	call := func(method, path, body string) int {
		r := httptest.NewRequest(method, path, bytes.NewReader([]byte(body))).WithContext(WithPeer(context.Background(), false))
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code
	}
	for _, c := range [][3]string{
		{"POST", "/v1/disconnect", ""},
		{"POST", "/v1/connect", `{"target":"","custom":true}`},
		{"POST", "/v1/account/login", `{"Account":"1234567890123456"}`},
		{"POST", "/v1/account/create", ""},
		{"POST", "/v1/account/logout", ""},
		{"POST", "/v1/devices/revoke", `{"PublicKey":"x"}`},
		{"DELETE", "/v1/custom", ""},
		{"GET", "/v1/devices", ""}, // the account's device list: other users of the computer
	} {
		if code := call(c[0], c[1], c[2]); code != http.StatusForbidden {
			t.Errorf("%s %s by a normal user with the lock on: %d", c[0], c[1], code)
		}
	}
	base := d.Settings()
	for name, change := range map[string]func(*Settings){
		"DNS filtering down": func(s *Settings) { s.DNSBlocking = 1 },
		"auto-connect off":   func(s *Settings) { s.AutoConnect = false },
		"multihop off":       func(s *Settings) { s.Multihop = false },
		"auto-reconnect off": func(s *Settings) { s.AutoReconnect = false },
	} {
		s := base
		change(&s)
		j, _ := json.Marshal(s)
		if code := call("PUT", "/v1/settings", string(j)); code != http.StatusForbidden {
			t.Errorf("%s by a normal user with the lock on: %d", name, code)
		}
	}
	if d.Settings().DNSBlocking != 2 || !d.Settings().AutoConnect || !d.Settings().Multihop {
		t.Fatal("settings changed anyway")
	}
	// With the kill switch off, a connect replaces a live tunnel; if it
	// fails traffic is unprotected, so it counts as disconnecting (H-5).
	d.settings.KillSwitch = "off"
	d.status.State = StateConnected
	if code := call("POST", "/v1/connect", `{"target":"nowhere"}`); code != http.StatusForbidden {
		t.Errorf("replacing a live tunnel with the kill switch off: %d", code)
	}
	d.status.State = StateDisconnected
	if code := call("POST", "/v1/connect", `{"target":"nowhere"}`); code == http.StatusForbidden {
		t.Error("connect while disconnected refused by the lock")
	}
	// Lock off: the desktop app (not elevated) still lists devices.
	d.settings.LockProtection = false
	if code := call("GET", "/v1/devices", ""); code == http.StatusForbidden {
		t.Error("device list refused with the lock off")
	}
}

// On Windows (every interactive user can open the pipe) a custom config,
// which redirects every user's traffic, needs an administrator even with
// the lock off.
func TestCustomImportNeedsAdminOnWindows(t *testing.T) {
	old := customNeedsAdmin
	customNeedsAdmin = true
	t.Cleanup(func() { customNeedsAdmin = old })
	d := newRecDaemon(t, &recBackend{})
	h := d.Handler()
	r := httptest.NewRequest("POST", "/v1/custom", bytes.NewReader([]byte(`{"Config":"x"}`))).WithContext(WithPeer(context.Background(), false))
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatalf("custom import by a normal user (lock off): %d", w.Code)
	}
	// An administrator gets past the check (the config itself is invalid).
	r = httptest.NewRequest("POST", "/v1/custom", bytes.NewReader([]byte(`{"Config":"x"}`))).WithContext(WithPeer(context.Background(), true))
	w = httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code == http.StatusForbidden {
		t.Fatalf("administrator refused: %d %s", w.Code, w.Body)
	}
}
