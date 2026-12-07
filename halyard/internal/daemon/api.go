package daemon

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"runtime"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
)

type peerKey struct{}

// WithPeer records, for one IPC connection, whether the operating system
// says the connecting process is an administrator.
func WithPeer(ctx context.Context, admin bool) context.Context {
	return context.WithValue(ctx, peerKey{}, admin)
}

func peerAdmin(r *http.Request) bool { a, _ := r.Context().Value(peerKey{}).(bool); return a }

// errNeedsAdmin is returned when the protection lock is on and a
// non-administrator tries to weaken protection.
var errNeedsAdmin = errors.New("protection is locked: this change needs an administrator (sudo halyard ..., or an elevated prompt on Windows)")

// customNeedsAdmin: on Windows every interactive user may open the pipe, and
// a custom configuration sends the whole machine's traffic (every user,
// every service) to a server nobody certified. Importing one therefore
// needs an elevated caller there, whatever the protection lock says. On
// Linux only members of the halyard group, added by root, reach the socket.
var customNeedsAdmin = runtime.GOOS == "windows"

var errCustomNeedsAdmin = errors.New("importing your own WireGuard server needs administrator rights on Windows (the app asks for them; or run `halyard import FILE` from an elevated prompt)")

// allowedWeakening checks a change against the protection lock.
func (d *Daemon) allowedWeakening(r *http.Request, what []string) error {
	d.mu.Lock()
	locked := d.settings.LockProtection
	d.mu.Unlock()
	if !locked || len(what) == 0 || peerAdmin(r) {
		return nil
	}
	return fmt.Errorf("%w (%v)", errNeedsAdmin, what)
}

// Handler is the IPC API used by the desktop app and the CLI.
func (d *Daemon) Handler() http.Handler {
	m := http.NewServeMux()
	ok := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json")
		if v == nil {
			v = map[string]bool{"ok": true}
		}
		json.NewEncoder(w).Encode(v)
	}
	bad := func(w http.ResponseWriter, err error) {
		w.Header().Set("Content-Type", "application/json")
		code := http.StatusBadRequest
		if errors.Is(err, ErrBusy) {
			code = http.StatusConflict
		}
		if errors.Is(err, errNeedsAdmin) || errors.Is(err, errCustomNeedsAdmin) {
			code = http.StatusForbidden
		}
		w.WriteHeader(code)
		json.NewEncoder(w).Encode(map[string]string{"error": err.Error()})
	}
	body := func(r *http.Request, v any) error {
		dec := json.NewDecoder(http.MaxBytesReader(nil, r.Body, 1<<20))
		dec.DisallowUnknownFields()
		return dec.Decode(v)
	}
	ctx := func(r *http.Request, t time.Duration) (context.Context, context.CancelFunc) {
		return context.WithTimeout(r.Context(), t)
	}

	m.HandleFunc("GET /v1/hello", func(w http.ResponseWriter, r *http.Request) {
		ok(w, map[string]any{"protocol": ipc.Protocol, "version": d.opts.Version})
	})
	m.HandleFunc("GET /v1/status", func(w http.ResponseWriter, r *http.Request) { ok(w, d.Status()) })
	m.HandleFunc("GET /v1/servers", func(w http.ResponseWriter, r *http.Request) {
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.refreshIfStale(c); err != nil {
			bad(w, err)
			return
		}
		v := d.Servers()
		if v == nil {
			v = []ServerView{}
		}
		ok(w, v)
	})
	// Locations that exist in the signed list but cannot be used: planned,
	// or registered but not reporting in. Never mixed into /v1/servers.
	m.HandleFunc("GET /v1/locations/unavailable", func(w http.ResponseWriter, r *http.Request) {
		ok(w, d.Unlisted())
	})
	m.HandleFunc("POST /v1/servers/refresh", func(w http.ResponseWriter, r *http.Request) {
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.RefreshServers(c); err != nil {
			bad(w, err)
			return
		}
		ok(w, nil)
	})
	m.HandleFunc("POST /v1/servers/probe", func(w http.ResponseWriter, r *http.Request) {
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.refreshIfStale(c); err != nil {
			bad(w, err)
			return
		}
		if err := d.Probe(c); err != nil {
			bad(w, err)
			return
		}
		ok(w, d.Servers())
	})
	m.HandleFunc("POST /v1/connect", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			Target string `json:"target"`
			Custom bool   `json:"custom"`
		}
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		var what []string
		if req.Custom {
			what = append(what, "connecting to a custom configuration")
		}
		// A new connection takes the current tunnel down first; if it then
		// fails, with the kill switch off, traffic goes out unprotected,
		// the same as disconnecting (red team H-5).
		if st := d.Status().State; d.Settings().KillSwitch == "off" && (st == StateConnected || st == StateReconnecting) {
			what = append(what, "replacing the current connection")
		}
		if err := d.allowedWeakening(r, what); err != nil {
			bad(w, err)
			return
		}
		if err := d.Connect(req.Target, req.Custom); err != nil {
			bad(w, err)
			return
		}
		ok(w, d.Status())
	})
	m.HandleFunc("POST /v1/disconnect", func(w http.ResponseWriter, r *http.Request) {
		// With "always", disconnecting leaves traffic blocked; otherwise it
		// goes out unprotected.
		if d.Settings().KillSwitch != "always" {
			if err := d.allowedWeakening(r, []string{"disconnecting"}); err != nil {
				bad(w, err)
				return
			}
		}
		if err := d.Disconnect(); err != nil {
			bad(w, err)
			return
		}
		ok(w, d.Status())
	})
	m.HandleFunc("GET /v1/settings", func(w http.ResponseWriter, r *http.Request) { ok(w, d.Settings()) })
	m.HandleFunc("PUT /v1/settings", func(w http.ResponseWriter, r *http.Request) {
		var s Settings
		if err := body(r, &s); err != nil {
			bad(w, err)
			return
		}
		if err := d.allowedWeakening(r, weakens(d.Settings(), s)); err != nil {
			bad(w, err)
			return
		}
		if err := d.SetSettings(s); err != nil {
			bad(w, err)
			return
		}
		ok(w, d.Settings())
	})
	m.HandleFunc("POST /v1/networks/trust", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Trust bool }
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		if req.Trust {
			if err := d.allowedWeakening(r, []string{"trusted networks"}); err != nil {
				bad(w, err)
				return
			}
		}
		ssid, err := d.TrustCurrentNetwork(req.Trust)
		if err != nil {
			bad(w, err)
			return
		}
		ok(w, map[string]string{"network": ssid})
	})
	m.HandleFunc("POST /v1/account/login", func(w http.ResponseWriter, r *http.Request) {
		if err := d.allowedWeakening(r, []string{"changing the account"}); err != nil {
			bad(w, err)
			return
		}
		var req struct{ Account string }
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.Login(c, req.Account); err != nil {
			bad(w, err)
			return
		}
		ok(w, nil)
	})
	m.HandleFunc("POST /v1/account/create", func(w http.ResponseWriter, r *http.Request) {
		if err := d.allowedWeakening(r, []string{"changing the account"}); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		acct, err := d.CreateAccount(c)
		if err != nil {
			bad(w, err)
			return
		}
		// Shown once so the user can write it down; the daemon keeps it only
		// in the keystore and never returns it again.
		ok(w, map[string]string{"account": acct})
	})
	m.HandleFunc("POST /v1/account/logout", func(w http.ResponseWriter, r *http.Request) {
		if err := d.allowedWeakening(r, []string{"logging out"}); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		d.Logout(c)
		ok(w, nil)
	})
	m.HandleFunc("GET /v1/devices", func(w http.ResponseWriter, r *http.Request) {
		// Every interactive user of the computer may reach the service
		// (on Windows, anyone who can open the pipe). With the protection
		// lock on, the account's device list is for administrators only.
		if err := d.allowedWeakening(r, []string{"listing this account's devices"}); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		v, err := d.Devices(c)
		if err != nil {
			bad(w, err)
			return
		}
		ok(w, v)
	})
	m.HandleFunc("POST /v1/devices/revoke", func(w http.ResponseWriter, r *http.Request) {
		if err := d.allowedWeakening(r, []string{"revoking devices"}); err != nil {
			bad(w, err)
			return
		}
		var req struct{ PublicKey string }
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.RevokeDevice(c, req.PublicKey); err != nil {
			bad(w, err)
			return
		}
		ok(w, nil)
	})
	m.HandleFunc("POST /v1/keys/rotate", func(w http.ResponseWriter, r *http.Request) {
		c, cancel := ctx(r, 30*time.Second)
		defer cancel()
		if err := d.RotateKey(c); err != nil {
			bad(w, err)
			return
		}
		ok(w, d.Status())
	})
	m.HandleFunc("POST /v1/custom", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Config string }
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		// A custom config sends traffic to a server nobody certified.
		if customNeedsAdmin && !peerAdmin(r) {
			bad(w, errCustomNeedsAdmin)
			return
		}
		if err := d.allowedWeakening(r, []string{"custom configuration"}); err != nil {
			bad(w, err)
			return
		}
		if err := d.ImportConfig(req.Config); err != nil {
			bad(w, err)
			return
		}
		ok(w, nil)
	})
	m.HandleFunc("DELETE /v1/custom", func(w http.ResponseWriter, r *http.Request) {
		if err := d.allowedWeakening(r, []string{"removing the custom configuration"}); err != nil {
			bad(w, err)
			return
		}
		d.RemoveCustom()
		ok(w, nil)
	})
	m.HandleFunc("POST /v1/speedtest", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Target string }
		if err := body(r, &req); err != nil {
			bad(w, err)
			return
		}
		c, cancel := ctx(r, 60*time.Second)
		defer cancel()
		res, err := d.SpeedTest(c, req.Target)
		if err != nil {
			bad(w, err)
			return
		}
		ok(w, res)
	})
	m.HandleFunc("GET /v1/speedtest", func(w http.ResponseWriter, r *http.Request) { ok(w, d.SpeedResults()) })
	m.HandleFunc("GET /v1/diagnostics", func(w http.ResponseWriter, r *http.Request) {
		ok(w, map[string]any{
			"version": d.opts.Version, "os": runtime.GOOS + "/" + runtime.GOARCH,
			"status": diagnosticStatus(d.Status()), "settings": diagnosticSettings(d.Settings()), "logs": d.Logs(),
			"note": "Contains no keys, account number or IP addresses of yours. Review before sharing.",
		})
	})
	m.HandleFunc("GET /v1/events", func(w http.ResponseWriter, r *http.Request) {
		fl, okf := w.(http.Flusher)
		if !okf {
			http.Error(w, "streaming unsupported", 500)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		ch, unsub := d.Subscribe()
		defer unsub()
		b, _ := json.Marshal(d.Status())
		fmt.Fprintf(w, "data: %s\n\n", b)
		fl.Flush()
		for {
			select {
			case <-r.Context().Done():
				return
			case b := <-ch:
				fmt.Fprintf(w, "data: %s\n\n", b)
				fl.Flush()
			}
		}
	})
	return m
}

// diagnosticStatus and diagnosticSettings remove what identifies this
// device or its networks from a support bundle: the device key, its
// tunnel addresses, the expected exit address, the excluded ranges, the
// hashed trusted networks and the server history.
func diagnosticStatus(st Status) Status {
	st.DevicePublic = ""
	st.TunnelAddrs = nil
	st.ExpectedExitIP = ""
	// Which servers, and since when: a location history, not a diagnosis.
	st.Server, st.Entry, st.ConnectedAt = nil, nil, nil
	return st
}

func diagnosticSettings(s Settings) Settings {
	s.Exclude = redactedCount(s.Exclude)
	s.TrustedNetworks = redactedCount(s.TrustedNetworks)
	s.Favorites, s.Recents = nil, nil
	return s
}

func redactedCount(v []string) []string {
	if len(v) == 0 {
		return nil
	}
	return []string{fmt.Sprintf("(%d entries removed)", len(v))}
}
