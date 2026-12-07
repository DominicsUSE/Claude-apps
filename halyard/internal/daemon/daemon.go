// Package daemon is the privileged half of the Halyard client. It owns the
// device keys, talks to the control plane, drives the tunnel backend and
// enforces the kill switch. The desktop UI is unprivileged and controls it
// over a local IPC socket; private keys never cross that socket.
package daemon

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/ipc"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/keystore"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/probe"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
)

type Options struct {
	StateDir   string
	ControlURL string
	PinnedKeys []ed25519.PublicKey
	RootKeys   []ed25519.PublicKey // optional: servers must be certified by one
	CAFile     string              // private test PKI only
	Backend    tunnel.Backend
	Version    string
	// MonitorInterval is how often the tunnel is checked (default 5 s).
	MonitorInterval time.Duration
}

func (o Options) monitorInterval() time.Duration {
	if o.MonitorInterval > 0 {
		return o.MonitorInterval
	}
	return 5 * time.Second
}

const (
	StateDisconnected = "disconnected"
	StateConnecting   = "connecting"
	StateConnected    = "connected"
	StateReconnecting = "reconnecting"
	StateBlocked      = "blocked" // kill switch holding traffic after a failure
	StateError        = "error"
)

type Status struct {
	State          string             `json:"state"`
	Profile        string             `json:"profile"` // "managed" | "custom" | ""
	Server         *ServerView        `json:"server,omitempty"`
	Entry          *ServerView        `json:"entry,omitempty"` // multihop entry
	ConnectedAt    *time.Time         `json:"connectedAt,omitempty"`
	Error          string             `json:"error,omitempty"`
	Protections    tunnel.Protections `json:"protections"`
	Stats          tunnel.Stats       `json:"stats"`
	HandshakeAge   float64            `json:"handshakeAgeSec"`
	TunnelAddrs    []string           `json:"tunnelAddrs,omitempty"`
	DNS            []string           `json:"dns,omitempty"`
	ExpectedExitIP string             `json:"expectedExitIP,omitempty"`
	Account        bool               `json:"account"`
	DevicePublic   string             `json:"devicePublicKey,omitempty"`
	KeyRotatedAt   *time.Time         `json:"keyRotatedAt,omitempty"`
	HasCustom      bool               `json:"hasCustomConfig"`
	Version        string             `json:"version"`
	ListUpdated    *time.Time         `json:"serverListUpdated,omitempty"`
	Protocol       string             `json:"protocol"`
	// Warnings are problems the service recovered from in a way the user
	// should know about (for example, a damaged rollback-protection store
	// rebuilt from the last signed list).
	Warnings []string `json:"warnings,omitempty"`
}

// persisted is non-secret state kept between runs.
type persisted struct {
	DevicePublic string    `json:"devicePublic"`
	Addresses    []string  `json:"addresses"`
	RotatedAt    time.Time `json:"rotatedAt"`
	WasConnected bool      `json:"wasConnected"` // true while a tunnel is up: crash recovery
	LastTarget   string    `json:"lastTarget"`
	LastProfile  string    `json:"lastProfile"`
}

type Daemon struct {
	opts     Options
	keys     *keystore.Store
	backend  tunnel.Backend
	http     *http.Client
	mu       sync.Mutex
	settings Settings
	p        persisted
	list     *serverlist.List
	listRaw  []byte
	// stale holds the servers of a genuine cached list that has expired.
	// It is never used to connect, only to keep those servers reachable
	// through the kill switch, so a computer that was off for longer than
	// a list lives can still reach the control plane's fallback paths.
	stale []netip.AddrPort

	ctlMu    sync.Mutex
	ctl      []netip.AddrPort      // control plane addresses, last resolved (also on disk)
	trust    serverlist.TrustState // anti-rollback memory, kept in the key store
	warnings []string
	meas     map[string]measurement
	failures map[string]int
	status   Status
	target   string
	cancel   context.CancelFunc
	busy     bool
	subsMu   sync.Mutex
	subs     map[chan []byte]struct{}
	logMu    sync.Mutex
	logRing  []string
	speed    map[string]*SpeedResult
}

func New(o Options) (*Daemon, error) {
	if err := os.MkdirAll(o.StateDir, 0o700); err != nil {
		return nil, err
	}
	ks, err := keystore.Open(filepath.Join(o.StateDir, "secrets"))
	if err != nil {
		return nil, err
	}
	hc, err := httpClient(o.CAFile)
	if err != nil {
		return nil, err
	}
	d := &Daemon{opts: o, keys: ks, backend: o.Backend, http: hc, settings: defaultSettings(),
		meas: map[string]measurement{}, failures: map[string]int{}, subs: map[chan []byte]struct{}{}, speed: map[string]*SpeedResult{}}
	if err := loadJSON(d.path("settings.json"), &d.settings); err == nil {
		if d.settings.validate() != nil {
			d.settings = defaultSettings()
		}
	}
	loadJSON(d.path("state.json"), &d.p)
	// Kept in the key store (DPAPI on Windows, root-only on Linux): what the
	// highest list serial, newest revocation lists and certificate serials
	// were, so old signed data cannot be replayed to this computer.
	damaged := false
	if b, err := ks.Get("trust"); err == nil {
		if err := json.Unmarshal(b, &d.trust); err != nil {
			damaged = true
			d.logf("rollback-protection store unreadable: %v", err)
		}
	} else if !errors.Is(err, keystore.ErrNotFound) {
		damaged = true
		d.logf("rollback-protection store unreadable: %v", err)
	}
	if damaged {
		d.trust = serverlist.TrustState{}
	}
	raw, rerr := os.ReadFile(d.path("servers.json"))
	if damaged {
		// Starting afresh would accept any older signed list and forget
		// revoked certificates. Rebuild the floor from the last signed
		// list this computer kept (expired or not), and say so.
		msg := "The rollback-protection store was damaged and was rebuilt from the last saved server list; protection against replayed older lists only covers what that list contained."
		if rerr != nil || d.rebuildTrust(raw) != nil {
			msg = "The rollback-protection store was damaged and no saved server list was left to rebuild it from; older signed server lists could be replayed to this computer until a current one is fetched."
		}
		d.warnings = append(d.warnings, msg)
		d.logf("%s", msg)
	}
	if rerr == nil {
		if err := d.acceptList(raw); errors.Is(err, serverlist.ErrExpired) {
			d.stale = staleEndpoints(raw, o.PinnedKeys)
		}
	}
	loadJSON(d.path("control-addrs.json"), &d.ctl)
	d.status = Status{State: StateDisconnected, Version: o.Version, Protocol: "WireGuard"}
	return d, nil
}

func (d *Daemon) path(n string) string { return filepath.Join(d.opts.StateDir, n) }

func httpClient(caFile string) (*http.Client, error) {
	tc := &tls.Config{MinVersion: tls.VersionTLS12}
	if caFile != "" {
		pem, err := os.ReadFile(caFile)
		if err != nil {
			return nil, err
		}
		pool := x509.NewCertPool()
		if !pool.AppendCertsFromPEM(pem) {
			return nil, errors.New("no certificates in CA file")
		}
		tc.RootCAs = pool
	}
	return &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{TLSClientConfig: tc, Proxy: nil}}, nil
}

var recoverAfterCrash = tunnel.RecoverAfterCrash // replaced in tests

func (d *Daemon) setPersistent(on bool) error {
	if p, ok := d.backend.(tunnel.Persistent); ok {
		return p.SetPersistent(on)
	}
	return nil
}

// Start restores state after a reboot or crash. It runs before the IPC
// socket accepts commands.
func (d *Daemon) Start(ctx context.Context) {
	d.mu.Lock()
	ks := d.settings.KillSwitch
	resume := d.p.WasConnected || d.settings.AutoConnect
	target, profile := d.p.LastTarget, d.p.LastProfile
	d.mu.Unlock()
	mustBlock := ks == "always" || (ks == "on" && d.p.WasConnected)
	if mustBlock {
		// Fail closed: a crash while connected must not open traffic. The
		// block goes up BEFORE the crashed run's tunnel and protection
		// table are cleared, and without a DNS lookup (which could take
		// seconds), so there is no moment without rules.
		if err := d.blockWith(false); err != nil {
			d.logf("kill switch: could not block: %v", err)
		}
	}
	recoverAfterCrash(d.opts.StateDir)
	// Keep the persistent guard in step with the setting (installs it on
	// upgrade, removes a leftover one).
	if err := d.setPersistent(ks == "always"); err != nil {
		d.logf("kill switch: %v", err)
	}
	if mustBlock {
		if err := d.block(); err != nil { // now with the control plane's current address
			d.logf("kill switch: could not block: %v", err)
		}
		d.setState(StateBlocked, "")
	}
	if resume {
		go func() {
			if err := d.Connect(target, profile == "custom"); err != nil {
				d.logf("resume: %v", err)
			}
		}()
	}
	go d.watchNetworks(ctx)
	go func() {
		// Keep loads and the server set current (the signed list expires
		// after six hours). Only the control plane is contacted.
		for {
			c, cancel := context.WithTimeout(ctx, 30*time.Second)
			if err := d.refreshIfStale(c); err != nil {
				d.logf("server list: %v", err)
			}
			cancel()
			select {
			case <-ctx.Done():
				return
			case <-time.After(15 * time.Minute):
			}
		}
	}()
}

// ---- events & logging ----

func (d *Daemon) Subscribe() (chan []byte, func()) {
	ch := make(chan []byte, 8)
	d.subsMu.Lock()
	d.subs[ch] = struct{}{}
	d.subsMu.Unlock()
	return ch, func() {
		d.subsMu.Lock()
		delete(d.subs, ch)
		d.subsMu.Unlock()
	}
}

func (d *Daemon) broadcast() {
	b, _ := json.Marshal(d.Status())
	d.subsMu.Lock()
	for ch := range d.subs {
		select {
		case ch <- b:
		default: // slow consumer: drop, the next update supersedes it
		}
	}
	d.subsMu.Unlock()
}

// logf keeps lines in memory only, and only when the user turned on
// diagnostics. Callers never pass keys, account numbers or user IPs.
func (d *Daemon) logf(format string, a ...any) {
	d.mu.Lock()
	on := d.settings.Diagnostics
	d.mu.Unlock()
	if !on {
		return
	}
	line := time.Now().UTC().Format("15:04:05 ") + redactLog(fmt.Sprintf(format, a...))
	d.logMu.Lock()
	d.logRing = append(d.logRing, line)
	if len(d.logRing) > 200 {
		d.logRing = d.logRing[len(d.logRing)-200:]
	}
	d.logMu.Unlock()
}

func (d *Daemon) Logs() []string {
	d.logMu.Lock()
	defer d.logMu.Unlock()
	return append([]string(nil), d.logRing...)
}

func (d *Daemon) setState(state, errMsg string) {
	d.mu.Lock()
	d.status.State, d.status.Error = state, errMsg
	if state != StateConnected {
		d.status.ConnectedAt = nil
	}
	d.mu.Unlock()
	d.broadcast()
}

func (d *Daemon) Status() Status {
	d.mu.Lock()
	s := d.status
	s.Account = d.hasAccountLocked()
	s.DevicePublic = d.p.DevicePublic
	if !d.p.RotatedAt.IsZero() {
		t := d.p.RotatedAt
		s.KeyRotatedAt = &t
	}
	if d.list != nil {
		t := d.list.GeneratedAt
		s.ListUpdated = &t
	}
	s.Warnings = slices.Clone(d.warnings)
	d.mu.Unlock()
	_, err := d.keys.Get("custom")
	s.HasCustom = err == nil
	s.Protections = d.backend.Protections()
	return s
}

func (d *Daemon) hasAccountLocked() bool {
	_, err := d.keys.Get("account")
	return err == nil
}

// ---- server list ----

func (d *Daemon) acceptList(raw []byte) error {
	var env serverlist.Envelope
	if err := json.Unmarshal(raw, &env); err != nil {
		return err
	}
	now := time.Now()
	l, err := serverlist.Verify(&env, d.opts.PinnedKeys, now)
	if err != nil {
		return err
	}
	// CheckFresh never accepts a list generated before the newest one seen,
	// so one dated far ahead would freeze this computer on it. Refuse it
	// (a clock more than a day behind breaks TLS as well).
	if l.GeneratedAt.After(now.Add(maxClockSkew)) {
		return fmt.Errorf("server list is dated %s, in the future: check this computer's clock", l.GeneratedAt.UTC().Format(time.RFC3339))
	}
	var notes []string
	defer func() { // logf takes d.mu: log after it is released
		for _, n := range notes {
			d.logf("%s", n)
		}
	}()
	d.mu.Lock()
	defer d.mu.Unlock()
	// Work on a copy: a refused list must not change what we remember.
	var st serverlist.TrustState
	cp, _ := json.Marshal(d.trust)
	json.Unmarshal(cp, &st)
	// A replayed older list (still signed and unexpired) could bring back a
	// removed server or an old key: never go backwards.
	if err := st.CheckFresh(l); err != nil {
		return err
	}
	if dropped := serverlist.ApplyTrust(l, d.opts.RootKeys, &st, time.Now()); len(dropped) > 0 {
		notes = append(notes, fmt.Sprintf("ignored %d server(s) without a valid certificate: %s", len(dropped), strings.Join(dropped, "; ")))
	}
	d.trust = st
	if d.keys != nil {
		b, _ := json.Marshal(st)
		if err := d.keys.Put("trust", b); err != nil {
			notes = append(notes, "could not save the trust state (rollback protection weakened): "+err.Error())
		}
	}
	d.list, d.listRaw = l, raw
	return nil
}

func (d *Daemon) RefreshServers(ctx context.Context) error {
	if d.opts.ControlURL == "" {
		return errors.New("no control plane configured")
	}
	req, _ := http.NewRequestWithContext(ctx, "GET", d.opts.ControlURL+"/v1/relays", nil)
	res, err := d.http.Do(req)
	if err != nil {
		return fmt.Errorf("server list: %w", err)
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return fmt.Errorf("server list: HTTP %d", res.StatusCode)
	}
	raw, err := readAll(res, 4<<20)
	if err != nil {
		return err
	}
	if err := d.acceptList(raw); err != nil {
		return fmt.Errorf("server list rejected: %w", err)
	}
	os.WriteFile(d.path("servers.json"), raw, 0o600)
	d.broadcast()
	return nil
}

// listGrace is how long past its expiry a list may still be used while the
// control plane cannot be reached. Without a limit, blocking the control
// plane would freeze the client on an old list for good, keeping servers
// whose certificates were revoked in the meantime.
var listGrace = 72 * time.Hour

const maxClockSkew = 24 * time.Hour

var lookupNetIP = net.DefaultResolver.LookupNetIP // replaced in tests

// rebuildTrust restores the rollback-protection state from a saved list
// (signature checked; expiry ignored, the list is not used to connect) and
// saves it.
func (d *Daemon) rebuildTrust(raw []byte) error {
	var env serverlist.Envelope
	if err := json.Unmarshal(raw, &env); err != nil {
		return err
	}
	l, err := serverlist.VerifySignature(&env, d.opts.PinnedKeys)
	if err != nil {
		return err
	}
	var st serverlist.TrustState
	if err := st.CheckFresh(l); err != nil {
		return err
	}
	serverlist.ApplyTrust(l, d.opts.RootKeys, &st, time.Now())
	d.trust = st
	b, _ := json.Marshal(st)
	return d.keys.Put("trust", b)
}

// staleEndpoints returns the server addresses of a genuine but expired
// list, for the kill switch only.
func staleEndpoints(raw []byte, pinned []ed25519.PublicKey) []netip.AddrPort {
	var env serverlist.Envelope
	if json.Unmarshal(raw, &env) != nil {
		return nil
	}
	l, err := serverlist.VerifySignature(&env, pinned)
	if err != nil {
		return nil
	}
	return serverEndpoints(l)
}

func serverEndpoints(l *serverlist.List) []netip.AddrPort {
	var r []netip.AddrPort
	for _, s := range l.Servers {
		if a, err := netip.ParseAddr(s.IPv4); err == nil {
			r = append(r, netip.AddrPortFrom(a, uint16(s.Port))) // #nosec G115 -- ports range-checked in serverlist.Verify
			if s.PingPort > 0 {
				r = append(r, netip.AddrPortFrom(a, uint16(s.PingPort))) // #nosec G115 -- ports range-checked in serverlist.Verify
			}
			if s.MultihopPort > 0 {
				r = append(r, netip.AddrPortFrom(a, uint16(s.MultihopPort))) // #nosec G115 -- ports range-checked in serverlist.Verify
			}
		}
	}
	return r
}

// refreshIfStale fetches the list when it is missing or older than ten
// minutes. A failed fetch is an error when there is no list, or the cached
// one expired more than listGrace ago.
func (d *Daemon) refreshIfStale(ctx context.Context) error {
	d.mu.Lock()
	stale := d.list == nil || time.Since(d.list.GeneratedAt) > 10*time.Minute || time.Since(d.list.GeneratedAt) < -10*time.Minute
	d.mu.Unlock()
	if !stale || d.opts.ControlURL == "" {
		return nil
	}
	err := d.RefreshServers(ctx)
	if err != nil {
		d.mu.Lock()
		have := d.list != nil
		var exp time.Time
		if have {
			exp = d.list.Expires
		}
		d.mu.Unlock()
		if !have {
			return err
		}
		if time.Since(exp) > listGrace {
			return fmt.Errorf("the server list expired on %s and cannot be refreshed: %w", exp.UTC().Format("2006-01-02 15:04 UTC"), err)
		}
		d.logf("using cached server list: %v", err)
	}
	return nil
}

func (d *Daemon) Servers() []ServerView {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.viewsLocked()
}

// Unlisted returns the signed list's planned and unavailable locations.
func (d *Daemon) Unlisted() []serverlist.Location {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := []serverlist.Location{}
	if d.list != nil {
		out = append(out, d.list.Unlisted...)
	}
	return out
}

func (d *Daemon) viewsLocked() []ServerView {
	if d.list == nil {
		return nil
	}
	out := make([]ServerView, 0, len(d.list.Servers))
	for _, s := range d.list.Servers {
		v := ServerView{Server: s, Virtual: s.Virtual(), LatencyMs: -1, Failures: d.failures[s.ID]}
		if m, ok := d.meas[s.ID]; ok && time.Since(m.at) < 15*time.Minute {
			v.LatencyMs, v.LossPct = m.latencyMs, m.lossPct
		}
		v.Favorite = slices.Contains(d.settings.Favorites, s.ID) || slices.Contains(d.settings.Favorites, s.Country)
		out = append(out, v)
	}
	return out
}

// Probe measures latency to every server's UDP echo port. It only runs while
// disconnected: through the tunnel the numbers would describe the current
// server's path rather than the user's.
func (d *Daemon) Probe(ctx context.Context) error {
	d.mu.Lock()
	connected := d.status.State == StateConnected
	var servers []serverlist.Server
	if d.list != nil {
		servers = d.list.Servers
	}
	d.mu.Unlock()
	if connected {
		return errors.New("latency is measured while disconnected; the cached results are shown")
	}
	d.probeServers(ctx, servers)
	return nil
}

var udpLatency = probe.UDPLatency // replaced in tests

// probeServers measures the given servers. Each probe goes out from the
// user's real address in clear (UDP echo), so callers keep the set as
// small as the decision needs.
func (d *Daemon) probeServers(ctx context.Context, servers []serverlist.Server) {
	sem := make(chan struct{}, 16)
	var wg sync.WaitGroup
	for _, s := range servers {
		if s.PingPort == 0 {
			continue
		}
		wg.Add(1)
		go func(s serverlist.Server) {
			defer wg.Done()
			sem <- struct{}{}
			defer func() { <-sem }()
			l, err := udpLatency(ctx, net.JoinHostPort(s.IPv4, fmt.Sprint(s.PingPort)), 5, 20*time.Millisecond, 800*time.Millisecond)
			m := measurement{latencyMs: -1, lossPct: 100, at: time.Now()}
			if err == nil {
				m = measurement{latencyMs: l.MedianMs, lossPct: l.LossPct, at: time.Now()}
			}
			d.mu.Lock()
			d.meas[s.ID] = m
			d.mu.Unlock()
		}(s)
	}
	wg.Wait()
	d.broadcast()
}

// ---- keys & account ----

func (d *Daemon) deviceKey() (wgtypes.Key, error) {
	b, err := d.keys.Get("device")
	if err != nil {
		return wgtypes.Key{}, err
	}
	return wgtypes.ParseKey(string(b))
}

func (d *Daemon) account() (string, error) {
	b, err := d.keys.Get("account")
	return string(b), err
}

func (d *Daemon) api(ctx context.Context, method, path string, body, out any) (int, error) {
	acct, err := d.account()
	if err != nil {
		return 0, errors.New("not logged in")
	}
	return d.apiAs(ctx, acct, method, path, body, out)
}

func (d *Daemon) apiAs(ctx context.Context, acct, method, path string, body, out any) (int, error) {
	var rd *strings.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rd = strings.NewReader(string(b))
	} else {
		rd = strings.NewReader("")
	}
	req, err := http.NewRequestWithContext(ctx, method, d.opts.ControlURL+path, rd)
	if err != nil {
		return 0, err
	}
	if acct != "" {
		req.Header.Set("Authorization", "Account "+acct)
	}
	req.Header.Set("Content-Type", "application/json")
	res, err := d.http.Do(req)
	if err != nil {
		return 0, err
	}
	defer res.Body.Close()
	raw, _ := readAll(res, 1<<20)
	if res.StatusCode >= 400 {
		var e struct{ Error string }
		json.Unmarshal(raw, &e)
		if e.Error == "" {
			e.Error = res.Status
		}
		return res.StatusCode, errors.New(e.Error)
	}
	if out != nil {
		json.Unmarshal(raw, out)
	}
	return res.StatusCode, nil
}

type Device struct {
	PublicKey string `json:"publicKey"`
	IPv4      string `json:"ipv4"`
	IPv6      string `json:"ipv6"`
	Created   string `json:"created"`
	ThisOne   bool   `json:"thisDevice"`
}

// Login checks the account number with the control plane and stores it in
// the keystore. It also registers this device's key.
func (d *Daemon) Login(ctx context.Context, acct string) error {
	acct = strings.ReplaceAll(strings.ReplaceAll(acct, " ", ""), "-", "")
	if len(acct) != 16 || strings.Trim(acct, "0123456789") != "" {
		return errors.New("an account number is 16 digits")
	}
	if _, err := d.apiAs(ctx, acct, "GET", "/v1/devices", nil, nil); err != nil {
		return err
	}
	if err := d.keys.Put("account", []byte(acct)); err != nil {
		return err
	}
	if err := d.ensureDevice(ctx, false); err != nil {
		return err
	}
	d.broadcast()
	return nil
}

func (d *Daemon) CreateAccount(ctx context.Context) (string, error) {
	var out struct{ Account string }
	if _, err := d.apiAs(ctx, "", "POST", "/v1/accounts", nil, &out); err != nil {
		return "", err
	}
	return out.Account, d.Login(ctx, out.Account)
}

// Logout removes this device from the account and deletes the local keys.
func (d *Daemon) Logout(ctx context.Context) error {
	d.Disconnect()
	if k, err := d.deviceKey(); err == nil {
		d.api(ctx, "DELETE", "/v1/devices/"+urlKey(k.PublicKey().String()), nil, nil)
	}
	d.keys.Delete("account")
	d.keys.Delete("device")
	d.mu.Lock()
	d.p.DevicePublic, d.p.Addresses, d.p.RotatedAt = "", nil, time.Time{}
	saveJSON(d.path("state.json"), d.p)
	d.mu.Unlock()
	d.broadcast()
	return nil
}

func urlKey(k string) string {
	return strings.NewReplacer("/", "%2F", "+", "%2B", "=", "%3D").Replace(k)
}

func (d *Daemon) Devices(ctx context.Context) ([]Device, error) {
	var out []Device
	if _, err := d.api(ctx, "GET", "/v1/devices", nil, &out); err != nil {
		return nil, err
	}
	d.mu.Lock()
	for i := range out {
		out[i].ThisOne = out[i].PublicKey == d.p.DevicePublic
	}
	d.mu.Unlock()
	return out, nil
}

func (d *Daemon) RevokeDevice(ctx context.Context, pub string) error {
	d.mu.Lock()
	self := pub == d.p.DevicePublic
	d.mu.Unlock()
	if self {
		return d.Logout(ctx)
	}
	_, err := d.api(ctx, "DELETE", "/v1/devices/"+urlKey(pub), nil, nil)
	return err
}

// ensureDevice makes sure this device has a key registered with the
// account, generating one on first use and rotating it when due.
func (d *Daemon) ensureDevice(ctx context.Context, forceRotate bool) error {
	key, err := d.deviceKey()
	var out Device
	if errors.Is(err, keystore.ErrNotFound) {
		key, err = wgtypes.GeneratePrivateKey()
		if err != nil {
			return err
		}
		if _, err := d.api(ctx, "POST", "/v1/devices", map[string]string{"publicKey": key.PublicKey().String()}, &out); err != nil {
			return fmt.Errorf("register device: %w", err)
		}
		if err := d.keys.Put("device", []byte(key.String())); err != nil {
			return err
		}
		d.saveDevice(key, out)
		d.logf("device registered")
		return nil
	} else if err != nil {
		return err
	}
	if rec, err := d.recoverRotation(ctx); errors.Is(err, errRotationUnchecked) {
		// Never start another rotation over a pending one: that would
		// overwrite "device-next" and, if the earlier swap did happen,
		// register a new device and orphan the swapped-in key. Keep the
		// current key; an explicit rotation reports why it cannot run.
		if forceRotate {
			return err
		}
		return nil
	} else if err != nil {
		return err
	} else if rec {
		key, _ = d.deviceKey()
	}
	d.mu.Lock()
	due := time.Since(d.p.RotatedAt) > time.Duration(d.settings.KeyRotationDays)*24*time.Hour
	d.mu.Unlock()
	if !due && !forceRotate {
		return nil
	}
	nk, err := wgtypes.GeneratePrivateKey()
	if err != nil {
		return err
	}
	// The old key stays stored until the control plane confirms the swap, so
	// a failure here leaves a working device rather than a lost one. The new
	// key is stored first as "device-next": if the swap happens but the
	// reply is lost (network, crash, power loss), recoverRotation finds the
	// new key registered and finishes the switch instead of losing the
	// device.
	if err := d.keys.Put("device-next", []byte(nk.String())); err != nil {
		return err
	}
	code, err := d.api(ctx, "PUT", "/v1/devices/"+urlKey(key.PublicKey().String()), map[string]string{"publicKey": nk.PublicKey().String()}, &out)
	if code == 404 {
		// The device was revoked (e.g. from another device): register afresh.
		d.keys.Delete("device-next")
		d.keys.Delete("device")
		return d.ensureDevice(ctx, false)
	}
	if err != nil {
		return fmt.Errorf("rotate key: %w", err)
	}
	if err := d.keys.Put("device", []byte(nk.String())); err != nil {
		return err
	}
	d.keys.Delete("device-next")
	d.saveDevice(nk, out)
	d.logf("device key rotated; new tunnel addresses")
	return nil
}

// errRotationUnchecked: an interrupted rotation is pending and the control
// plane could not be asked whether it made the swap.
var errRotationUnchecked = errors.New("an interrupted key rotation cannot be checked yet; try again later")

// recoverRotation finishes or abandons a key rotation that was interrupted
// after its new key was chosen. It reports whether the device key changed.
// If the control plane cannot be asked, the old key is kept for now: if the
// swap did happen, connecting fails until the next attempt finishes it.
func (d *Daemon) recoverRotation(ctx context.Context) (bool, error) {
	b, err := d.keys.Get("device-next")
	if errors.Is(err, keystore.ErrNotFound) {
		return false, nil
	} else if err != nil {
		return false, err
	}
	nk, err := wgtypes.ParseKey(string(b))
	if err != nil {
		d.keys.Delete("device-next")
		return false, nil
	}
	var list []Device
	if _, err := d.api(ctx, "GET", "/v1/devices", nil, &list); err != nil {
		d.logf("cannot check an interrupted key rotation yet: %v", err)
		return false, fmt.Errorf("%w (%v)", errRotationUnchecked, err)
	}
	for _, dev := range list {
		if dev.PublicKey == nk.PublicKey().String() {
			// The control plane made the swap; its reply was lost.
			if err := d.keys.Put("device", b); err != nil {
				return false, err
			}
			d.keys.Delete("device-next")
			d.saveDevice(nk, dev)
			d.logf("finished an interrupted key rotation")
			return true, nil
		}
	}
	// The swap never happened: the old key is still the registered one.
	d.keys.Delete("device-next")
	return false, nil
}

func (d *Daemon) saveDevice(k wgtypes.Key, dev Device) {
	d.mu.Lock()
	d.p.DevicePublic = k.PublicKey().String()
	d.p.Addresses = []string{dev.IPv4, dev.IPv6}
	d.p.RotatedAt = time.Now()
	saveJSON(d.path("state.json"), d.p)
	d.mu.Unlock()
}

// RotateKey rotates now; a connected tunnel is re-established with the new key.
func (d *Daemon) RotateKey(ctx context.Context) error {
	if err := d.ensureDevice(ctx, true); err != nil {
		return err
	}
	d.mu.Lock()
	connected := d.status.State == StateConnected
	target := d.target
	d.mu.Unlock()
	if connected {
		go d.Connect(target, false)
	}
	d.broadcast()
	return nil
}

// ImportConfig stores a wg-quick file for a self-hosted server. The whole
// file goes into the keystore because it contains a private key.
func (d *Daemon) ImportConfig(text string) error {
	c, err := wgconf.Parse(text)
	if err != nil {
		return err
	}
	if v4, v6 := c.FullTunnel(); !v4 || !v6 {
		return errors.New("only full-tunnel configs can be imported (AllowedIPs = 0.0.0.0/0, ::/0) so that leak protection applies")
	}
	if err := d.keys.Put("custom", []byte(text)); err != nil {
		return err
	}
	d.broadcast()
	return nil
}

func (d *Daemon) RemoveCustom() error {
	err := d.keys.Delete("custom")
	d.broadcast()
	return err
}

// ---- connection ----

var ErrBusy = errors.New("another connection change is in progress")

// Connect brings up a tunnel to target (see pick) or to the imported config.
// With the kill switch on, traffic is blocked from the first moment until the
// tunnel's own protections are confirmed active.
func (d *Daemon) Connect(target string, custom bool) error {
	d.mu.Lock()
	if d.busy {
		d.mu.Unlock()
		return ErrBusy
	}
	d.busy = true
	if d.cancel != nil {
		d.cancel()
		d.cancel = nil
	}
	ks := d.settings.KillSwitch
	reconnecting := d.status.State == StateConnected || d.status.State == StateReconnecting
	d.mu.Unlock()
	defer func() { d.mu.Lock(); d.busy = false; d.mu.Unlock() }()

	if reconnecting {
		d.setState(StateReconnecting, "")
	} else {
		d.setState(StateConnecting, "")
	}
	if ks != "off" {
		if err := d.block(); err != nil {
			// Never silently continue without the protection the user chose.
			d.setState(StateError, "kill switch could not be enabled: "+err.Error())
			return err
		}
	}
	d.backend.Down()

	var err error
	if custom {
		err = d.connectCustom()
	} else {
		err = d.connectManaged(target)
	}
	if err == nil {
		return nil
	}
	d.logf("connect failed: %v", err)
	d.backend.Down()
	if ks != "off" {
		d.setState(StateBlocked, err.Error())
	} else {
		d.backend.Unblock()
		d.setState(StateError, err.Error())
	}
	d.mu.Lock()
	d.p.WasConnected = ks != "off"
	saveJSON(d.path("state.json"), d.p)
	d.mu.Unlock()
	return err
}

func (d *Daemon) connectManaged(target string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	if err := d.refreshIfStale(ctx); err != nil {
		return err
	}
	if err := d.ensureDevice(ctx, false); err != nil {
		return err
	}
	key, err := d.deviceKey()
	if err != nil {
		return err
	}
	err = d.connectCandidates(ctx, key, target)
	if err == nil {
		return nil
	}
	// Every candidate failed. A home server's address may have changed, or
	// servers may have been replaced: fetch the list again and retry once
	// if anything about the servers changed.
	d.mu.Lock()
	before := d.listRaw
	d.mu.Unlock()
	if rerr := d.RefreshServers(ctx); rerr == nil {
		d.mu.Lock()
		changed := !bytes.Equal(serversOf(before), serversOf(d.listRaw))
		d.mu.Unlock()
		if changed {
			d.logf("server list changed; retrying")
			if err = d.connectCandidates(ctx, key, target); err == nil {
				return nil
			}
		}
	}
	return err
}

// serversOf extracts the server entries of a raw signed list, ignoring
// timestamps and loads that change with every refresh.
func serversOf(raw []byte) []byte {
	var env serverlist.Envelope
	if json.Unmarshal(raw, &env) != nil {
		return nil
	}
	p, _ := base64.StdEncoding.DecodeString(env.Payload)
	var l serverlist.List
	if json.Unmarshal(p, &l) != nil {
		return nil
	}
	type addr struct {
		ID, IPv4, IPv6, PublicKey string
		Port                      int
	}
	var out []addr
	for _, s := range l.Servers {
		out = append(out, addr{s.ID, s.IPv4, s.IPv6, s.PublicKey, s.Port})
	}
	b, _ := json.Marshal(out)
	return b
}

func (d *Daemon) connectCandidates(ctx context.Context, key wgtypes.Key, target string) error {
	d.mu.Lock()
	views := d.viewsLocked()
	multihop, entryWant := d.settings.Multihop, d.settings.MultihopEntry
	connected := d.status.State == StateConnected
	d.mu.Unlock()
	set := probeSet(views, target, multihop, entryWant)
	measured := slices.ContainsFunc(set, func(v ServerView) bool { return v.LatencyMs >= 0 })
	if !measured && len(set) > 1 && !connected {
		servers := make([]serverlist.Server, len(set))
		for i, v := range set {
			servers[i] = v.Server
		}
		d.probeServers(ctx, servers)
		d.mu.Lock()
		views = d.viewsLocked()
		d.mu.Unlock()
	}
	cands := pick(views, target)
	if len(cands) == 0 {
		if target == "" {
			return errors.New("no servers are available right now")
		}
		return fmt.Errorf("no available server matches %q", target)
	}
	if len(cands) > 3 {
		cands = cands[:3]
	}
	var lastErr error
	for _, c := range cands {
		entry, err := d.multihopEntry(views, c)
		if err != nil {
			return err
		}
		if err := d.tryServer(key, c, entry); err != nil {
			lastErr = err
			d.mu.Lock()
			d.failures[c.ID]++
			d.mu.Unlock()
			d.logf("server %s failed: %v", c.ID, err)
			continue
		}
		d.mu.Lock()
		delete(d.failures, c.ID)
		d.target = target
		d.p.LastTarget, d.p.LastProfile = target, "managed"
		if !d.settings.NoRecents {
			d.settings.Recents = append([]string{c.ID}, slices.DeleteFunc(d.settings.Recents, func(s string) bool { return s == c.ID })...)
			if len(d.settings.Recents) > 5 {
				d.settings.Recents = d.settings.Recents[:5]
			}
		}
		saveJSON(d.path("settings.json"), d.settings)
		d.mu.Unlock()
		return nil
	}
	if target != "" {
		// Failover stays inside the location the user chose: switching
		// country would silently change whose jurisdiction the traffic
		// exits in. Quick connect (no target) fails over anywhere.
		return fmt.Errorf("no server for %q answers (%v); choose another location or use quick connect", target, lastErr)
	}
	return lastErr
}

func (d *Daemon) multihopEntry(views []ServerView, exit ServerView) (*ServerView, error) {
	d.mu.Lock()
	on, want := d.settings.Multihop, d.settings.MultihopEntry
	d.mu.Unlock()
	if !on {
		return nil, nil
	}
	if exit.MultihopPort == 0 {
		return nil, fmt.Errorf("%s does not accept multihop connections", exit.ID)
	}
	for _, v := range pick(views, want) {
		// Entry and exit in different countries, so one jurisdiction does
		// not see both sides.
		if v.ID != exit.ID && v.PhysicalCountry != exit.PhysicalCountry {
			v := v
			return &v, nil
		}
	}
	return nil, errors.New("no suitable multihop entry server (it must be in a different country from the exit)")
}

func (d *Daemon) tryServer(key wgtypes.Key, s ServerView, entry *ServerView) error {
	pub, err := wgtypes.ParseKey(s.PublicKey)
	if err != nil {
		return fmt.Errorf("server key: %w", err)
	}
	ip, err := netip.ParseAddr(s.IPv4)
	if err != nil {
		return err
	}
	ep := netip.AddrPortFrom(ip, uint16(s.Port)) // #nosec G115 -- ports range-checked in serverlist.Verify
	if entry != nil {
		eip, err := netip.ParseAddr(entry.IPv4)
		if err != nil {
			return err
		}
		ep = netip.AddrPortFrom(eip, uint16(s.MultihopPort)) // #nosec G115 -- ports range-checked in serverlist.Verify
	}
	d.mu.Lock()
	addrs := d.p.Addresses
	lvl := d.settings.DNSBlocking
	d.mu.Unlock()
	cfg := &wgconf.Config{PrivateKey: key, MTU: 1380, Peer: wgconf.Peer{
		PublicKey: pub, Endpoint: ep.String(), PersistentKeepalive: 25,
		AllowedIPs: []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0"), netip.MustParsePrefix("::/0")}}}
	if entry != nil {
		cfg.MTU = 1340 // headroom for the extra hop's NAT path
	}
	for _, a := range addrs {
		p, err := checkDeviceAddr(a)
		if err != nil {
			return err
		}
		cfg.Addresses = append(cfg.Addresses, p)
	}
	cfg.DNS = []netip.Addr{netip.MustParseAddr(serverlist.ResolverV4(lvl)), netip.MustParseAddr(serverlist.ResolverV6(lvl))}
	if err := d.up(cfg, ep); err != nil {
		return err
	}
	d.mu.Lock()
	sv := s
	d.status.Server, d.status.Entry = &sv, entry
	d.status.Profile = "managed"
	d.status.ExpectedExitIP = s.IPv4
	d.mu.Unlock()
	d.connected()
	return nil
}

// reservedTunnelAddrs are inside tunnelRanges but belong to the node:
// the network address, the gateway and the resolvers.
var reservedTunnelAddrs = []netip.Prefix{
	netip.MustParsePrefix("10.64.0.0/31"), netip.MustParsePrefix("10.127.255.0/24"),
	netip.MustParsePrefix("fd68:616c::/127"), netip.MustParsePrefix("fd68:616c::53:0/112"),
}

// checkDeviceAddr accepts a device address from the control plane only if
// it is a single address (/32 or /128) inside the tunnel's own ranges and
// not one of the node's. Anything else (a LAN /24, someone else's network,
// the resolver's address) would make this computer treat other hosts as
// on-link or answer for them.
func checkDeviceAddr(s string) (netip.Prefix, error) {
	p, err := netip.ParsePrefix(s)
	if err != nil {
		return netip.Prefix{}, fmt.Errorf("device address: %w", err)
	}
	if p.Bits() != p.Addr().BitLen() || p.Addr().Zone() != "" || p.Addr().Is4In6() {
		return netip.Prefix{}, fmt.Errorf("device address %s refused: not a single address", s)
	}
	if !slices.ContainsFunc(tunnelRanges, func(t netip.Prefix) bool { return t.Contains(p.Addr()) }) ||
		slices.ContainsFunc(reservedTunnelAddrs, func(t netip.Prefix) bool { return t.Contains(p.Addr()) }) {
		return netip.Prefix{}, fmt.Errorf("device address %s refused: outside the tunnel's address ranges", s)
	}
	return p, nil
}

func (d *Daemon) connectCustom() error {
	text, err := d.keys.Get("custom")
	if err != nil {
		return errors.New("no imported configuration")
	}
	cfg, err := wgconf.Parse(string(text))
	if err != nil {
		return err
	}
	host, port, _ := net.SplitHostPort(cfg.Peer.Endpoint)
	addr, err := netip.ParseAddr(host)
	if err != nil {
		ips, rerr := net.DefaultResolver.LookupNetIP(context.Background(), "ip", host)
		if rerr != nil || len(ips) == 0 {
			return fmt.Errorf("resolve %s: %v", host, rerr)
		}
		addr = ips[0].Unmap()
	}
	var pn uint16
	fmt.Sscan(port, &pn)
	ep := netip.AddrPortFrom(addr, pn)
	if err := d.up(cfg, ep); err != nil {
		return err
	}
	d.mu.Lock()
	d.status.Server, d.status.Entry, d.status.Profile = nil, nil, "custom"
	d.status.ExpectedExitIP = ""
	d.p.LastProfile = "custom"
	d.mu.Unlock()
	d.connected()
	return nil
}

// up starts the tunnel and waits for a real WireGuard handshake. A tunnel
// without a handshake is not reported as connected.
func (d *Daemon) up(cfg *wgconf.Config, ep netip.AddrPort) error {
	d.mu.Lock()
	opts := tunnel.Options{KillSwitch: d.settings.KillSwitch != "off", AllowLAN: d.settings.AllowLAN}
	for _, e := range d.settings.Exclude {
		if p, err := netip.ParsePrefix(e); err == nil {
			opts.Exclude = append(opts.Exclude, p.Masked())
		}
	}
	d.mu.Unlock()
	if opts.KillSwitch {
		// Allow the new endpoint through the blocked state for the handshake.
		d.block(ep)
	}
	if err := d.backend.Up(cfg, ep, opts); err != nil {
		return err
	}
	deadline := time.Now().Add(20 * time.Second)
	for time.Now().Before(deadline) {
		if st, err := d.backend.Stats(); err == nil && !st.LastHandshake.IsZero() {
			d.mu.Lock()
			d.status.TunnelAddrs, d.status.DNS = nil, nil
			for _, a := range cfg.Addresses {
				d.status.TunnelAddrs = append(d.status.TunnelAddrs, a.String())
			}
			for _, a := range cfg.DNS {
				d.status.DNS = append(d.status.DNS, a.String())
			}
			d.mu.Unlock()
			return nil
		}
		time.Sleep(200 * time.Millisecond)
	}
	d.backend.Down()
	return errors.New("no WireGuard handshake within 20 seconds (server unreachable, or this device's key is not on the server yet)")
}

func (d *Daemon) connected() {
	// The tunnel's protections are in place; the blocked state can go.
	d.backend.Unblock()
	now := time.Now()
	ctx, cancel := context.WithCancel(context.Background())
	d.mu.Lock()
	d.status.ConnectedAt = &now
	d.status.State, d.status.Error = StateConnected, ""
	d.cancel = cancel
	d.p.WasConnected = true
	saveJSON(d.path("state.json"), d.p)
	d.mu.Unlock()
	d.broadcast()
	go d.monitor(ctx)
}

// monitor watches the tunnel's health. Two signals, whichever fires first:
//
//   - Liveness probe (Halyard servers): when nothing has been received for a
//     few seconds, a UDP echo goes to the server's tunnel address. Three
//     misses in a row (~15 s) mean the path is dead.
//   - Handshake age (any server): WireGuard re-handshakes at least every two
//     minutes on a live tunnel with keepalive, so none for 3 min means dead.
//
// A dead path covers sleep/wake, a network switch that roaming could not
// survive, and server failure. Recovery is a reconnect with failover to the
// next best server; the kill switch blocks traffic throughout.
func (d *Daemon) monitor(ctx context.Context) {
	t := time.NewTicker(d.opts.monitorInterval())
	defer t.Stop()
	var lastRx uint64
	misses := 0
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		st, err := d.backend.Stats()
		d.mu.Lock()
		if err == nil {
			d.status.Stats = st
			d.status.HandshakeAge = time.Since(st.LastHandshake).Seconds()
		}
		auto := d.settings.AutoReconnect
		target, profile := d.target, d.status.Profile
		ks := d.settings.KillSwitch
		d.mu.Unlock()
		d.broadcast()
		dead := err != nil || time.Since(st.LastHandshake) > 3*time.Minute+10*time.Second
		if !dead && profile == "managed" {
			if st.RxBytes != lastRx {
				misses = 0
			} else {
				pctx, cancel := context.WithTimeout(ctx, 2*time.Second)
				_, perr := probe.UDPLatency(pctx, net.JoinHostPort(serverlist.GatewayV4, "7"), 1, 0, 2*time.Second)
				cancel()
				if perr != nil {
					misses++
				} else {
					misses = 0
				}
			}
			if st2, err := d.backend.Stats(); err == nil {
				lastRx = st2.RxBytes
			}
			dead = misses >= 3
		}
		if !dead {
			continue
		}
		d.mu.Lock()
		if d.status.Server != nil {
			d.failures[d.status.Server.ID]++
		}
		d.mu.Unlock()
		d.logf("connection lost")
		if auto {
			go d.Connect(target, profile == "custom")
			return
		}
		d.mu.Lock()
		d.cancel = nil
		d.mu.Unlock()
		if ks != "off" {
			d.block()
			d.backend.Down()
			d.setState(StateBlocked, "connection lost; traffic is blocked by the kill switch")
		} else {
			d.backend.Down()
			d.setState(StateError, "connection lost")
		}
		return
	}
}

// Disconnect is the user's explicit choice. With the kill switch on
// "always", traffic stays blocked afterwards.
func (d *Daemon) Disconnect() error {
	d.mu.Lock()
	if d.cancel != nil {
		d.cancel()
		d.cancel = nil
	}
	always := d.settings.KillSwitch == "always"
	d.p.WasConnected = false
	saveJSON(d.path("state.json"), d.p)
	d.status.Server, d.status.Entry, d.status.Stats, d.status.TunnelAddrs, d.status.DNS = nil, nil, tunnel.Stats{}, nil, nil
	d.status.ExpectedExitIP = ""
	d.mu.Unlock()
	if always {
		if err := d.block(); err != nil {
			return err
		}
	}
	err := d.backend.Down()
	if !always {
		d.backend.Unblock()
	}
	d.setState(StateDisconnected, "")
	return err
}

// block installs the blocked state, allowing only what the daemon needs to
// reconnect: VPN server endpoints and the control plane.
func (d *Daemon) block(extra ...netip.AddrPort) error { return d.blockWith(true, extra...) }

// blockWith builds the blocked state's allow list. Without lookup, the
// control plane's addresses come only from the cache.
func (d *Daemon) blockWith(lookup bool, extra ...netip.AddrPort) error {
	d.mu.Lock()
	r := tunnel.BlockRules{AllowLAN: d.settings.AllowLAN, Allow: extra}
	if d.list != nil {
		r.Allow = append(r.Allow, serverEndpoints(d.list)...)
	} else {
		r.Allow = append(r.Allow, d.stale...)
	}
	d.mu.Unlock()
	if lookup {
		r.Control = append(r.Control, d.controlAddrs()...)
	} else {
		d.ctlMu.Lock()
		r.Control = append(r.Control, d.ctl...)
		d.ctlMu.Unlock()
	}
	return d.backend.Block(r)
}

// controlAddrs resolves the control plane and remembers the answer, also
// on disk: after a reboot with the kill switch on, DNS is blocked before
// it can be asked, and without the saved addresses the computer could
// never reach the control plane again.
func (d *Daemon) controlAddrs() []netip.AddrPort {
	d.ctlMu.Lock()
	defer d.ctlMu.Unlock()
	if d.opts.ControlURL == "" {
		return nil
	}
	u := strings.TrimPrefix(strings.TrimPrefix(d.opts.ControlURL, "https://"), "http://")
	hostport, _, _ := strings.Cut(u, "/")
	host, port, err := net.SplitHostPort(hostport)
	if err != nil {
		host, port = hostport, "443"
		if strings.HasPrefix(d.opts.ControlURL, "http://") {
			port = "80"
		}
	}
	var pn uint16
	fmt.Sscan(port, &pn)
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	ips, err := lookupNetIP(ctx, "ip", host)
	if err != nil || len(ips) == 0 {
		return d.ctl // resolution is blocked while blocking: keep the last answer
	}
	var got []netip.AddrPort
	for _, ip := range ips {
		got = append(got, netip.AddrPortFrom(ip.Unmap(), pn))
	}
	if !slices.Equal(got, d.ctl) {
		d.ctl = got
		if err := saveJSON(d.path("control-addrs.json"), d.ctl); err != nil {
			d.logf("could not save the control plane's address: %v", err)
		}
	}
	return d.ctl
}

// ---- settings ----

func (d *Daemon) Settings() Settings {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.settings
}

func (d *Daemon) SetSettings(s Settings) error {
	if err := s.validate(); err != nil {
		return err
	}
	if s.NoRecents {
		s.Recents = nil
	}
	d.mu.Lock()
	old := d.settings
	d.settings = s
	err := saveJSON(d.path("settings.json"), s)
	state := d.status.State
	target, profile := d.target, d.status.Profile
	d.mu.Unlock()
	if err != nil {
		return err
	}
	if !s.Diagnostics {
		d.logMu.Lock()
		d.logRing = nil
		d.logMu.Unlock()
	}
	// The persistent guard follows "always" (Windows; a no-op elsewhere).
	// A failure is an error, never a silent downgrade.
	if (old.KillSwitch == "always") != (s.KillSwitch == "always") {
		if err := d.setPersistent(s.KillSwitch == "always"); err != nil {
			// Keep the setting truthful: it stays as it was.
			d.mu.Lock()
			d.settings = old
			saveJSON(d.path("settings.json"), old)
			d.mu.Unlock()
			return err
		}
	}
	// Apply changes that affect the live connection or the blocked state.
	switch {
	case state == StateConnected && (old.KillSwitch != s.KillSwitch || old.AllowLAN != s.AllowLAN ||
		old.DNSBlocking != s.DNSBlocking || old.Multihop != s.Multihop || old.MultihopEntry != s.MultihopEntry ||
		!slices.Equal(old.Exclude, s.Exclude)):
		go d.Connect(target, profile == "custom")
	case state != StateConnected && state != StateConnecting && state != StateReconnecting:
		if s.KillSwitch == "always" {
			if err := d.block(); err != nil {
				return err
			}
		} else if state == StateDisconnected || s.KillSwitch == "off" {
			d.backend.Unblock()
			if state == StateBlocked {
				d.setState(StateDisconnected, "")
			}
		}
	}
	d.broadcast()
	return nil
}

func (d *Daemon) TrustCurrentNetwork(trust bool) (string, error) {
	ssid := currentSSID()
	if ssid == "" {
		return "", errors.New("not connected to a Wi-Fi network")
	}
	h := networkHash(d.opts.StateDir, ssid)
	s := d.Settings()
	s.TrustedNetworks = slices.DeleteFunc(s.TrustedNetworks, func(x string) bool { return x == h })
	if trust {
		s.TrustedNetworks = append(s.TrustedNetworks, h)
	}
	return ssid, d.SetSettings(s)
}

// watchNetworks connects automatically when the device joins a Wi-Fi network
// that is not trusted, if the user enabled that.
func (d *Daemon) watchNetworks(ctx context.Context) {
	t := time.NewTicker(5 * time.Second)
	defer t.Stop()
	last := ""
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		ssid := currentSSID()
		if ssid == last {
			continue
		}
		last = ssid
		s := d.Settings()
		if ssid == "" || !s.AutoConnectUntrusted || slices.Contains(s.TrustedNetworks, networkHash(d.opts.StateDir, ssid)) {
			continue
		}
		d.mu.Lock()
		state := d.status.State
		d.mu.Unlock()
		if state == StateDisconnected || state == StateBlocked || state == StateError {
			d.logf("untrusted Wi-Fi joined: connecting")
			go d.Connect(d.p.LastTarget, false)
		}
	}
}

func readAll(res *http.Response, limit int64) ([]byte, error) {
	b := make([]byte, 0, 4096)
	buf := make([]byte, 32<<10)
	for {
		n, err := res.Body.Read(buf)
		b = append(b, buf[:n]...)
		if int64(len(b)) > limit {
			return nil, errors.New("response too large")
		}
		if err != nil {
			return b, nil
		}
	}
}

// Shutdown runs when the daemon stops (service stop, system shutdown). The
// tunnel goes down; the persisted state makes the next start restore it.
// With the kill switch on "always" the block stays in place: on Linux the
// nftables table outlives the process, so traffic stays blocked until the
// next start (or `halyardd recover`). On Windows see the persistent WFP
// guard.
func (d *Daemon) Shutdown() {
	d.mu.Lock()
	if d.cancel != nil {
		d.cancel()
		d.cancel = nil
	}
	always := d.settings.KillSwitch == "always"
	d.mu.Unlock()
	if always {
		if err := d.blockWith(false); err != nil {
			d.logf("kill switch: could not keep the block on shutdown: %v", err)
		}
		d.backend.Down()
		return
	}
	d.backend.Down()
	d.backend.Unblock()
}

// IPCIdentity returns the key the service signs its IPC responses with,
// creating it on first use. It lives in the key store (DPAPI-protected,
// SYSTEM-only on Windows; root-only on Linux), so a local user who
// impersonates the service's pipe or socket cannot sign as it.
func (d *Daemon) IPCIdentity() (ed25519.PrivateKey, error) {
	seed, err := d.keys.Get("ipc-identity")
	if errors.Is(err, keystore.ErrNotFound) {
		seed = make([]byte, ed25519.SeedSize)
		if _, err := rand.Read(seed); err != nil {
			return nil, err
		}
		if err := d.keys.Put("ipc-identity", seed); err != nil {
			return nil, err
		}
	} else if err != nil {
		return nil, err
	}
	return ipc.IdentityKey(seed)
}
