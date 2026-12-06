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
