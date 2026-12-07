package daemon

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync/atomic"
	"testing"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/control"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/keystore"
)

// Key rotation against a real control plane: new key, new addresses, and
// recovery when the rotation is interrupted before or after the control
// plane made the swap.
func TestRotationNewAddressAndRecovery(t *testing.T) {
	needsStore(t)
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	st, err := control.OpenStore(filepath.Join(t.TempDir(), "store.json"))
	if err != nil {
		t.Fatal(err)
	}
	cp := control.New(control.Config{Pepper: []byte("test-pepper-0123456789"), SigningKey: priv, OpenRegistration: true, MaxDevices: 5}, st)
	// mode 0: pass through; 1: forward the PUT but lose the reply;
	// 2: lose the PUT before it reaches the control plane.
	var mode atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "PUT" && mode.Load() == 2 {
			http.Error(w, "network down", http.StatusBadGateway)
			return
		}
		if r.Method == "PUT" && mode.Load() == 1 {
			cp.ServeHTTP(httptest.NewRecorder(), r)
			http.Error(w, "connection lost", http.StatusBadGateway)
			return
		}
		cp.ServeHTTP(w, r)
	}))
	defer srv.Close()

	res, err := http.Post(srv.URL+"/v1/accounts", "application/json", nil)
	if err != nil {
		t.Fatal(err)
	}
	var acct map[string]string
	json.NewDecoder(res.Body).Decode(&acct)
	res.Body.Close()

	dir := t.TempDir()
	ks, err := keystore.Open(filepath.Join(dir, "secrets"))
	if err != nil {
		t.Fatal(err)
	}
	ks.Put("account", []byte(acct["account"]))
	d := &Daemon{opts: Options{StateDir: dir, ControlURL: srv.URL}, keys: ks, http: http.DefaultClient, settings: defaultSettings()}
	ctx := context.Background()
	registered := func() map[string]Device {
		var list []Device
		if _, err := d.api(ctx, "GET", "/v1/devices", nil, &list); err != nil {
			t.Fatal(err)
		}
		m := map[string]Device{}
		for _, x := range list {
			m[x.PublicKey] = x
		}
		return m
	}

	if err := d.ensureDevice(ctx, false); err != nil {
		t.Fatal(err)
	}
	k0, a0 := d.p.DevicePublic, append([]string(nil), d.p.Addresses...)

	// Normal rotation: new key and new addresses, old key gone.
	if err := d.ensureDevice(ctx, true); err != nil {
		t.Fatal(err)
	}
	k1, a1 := d.p.DevicePublic, append([]string(nil), d.p.Addresses...)
	reg := registered()
	if k1 == k0 || a1[0] == a0[0] || a1[1] == a0[1] {
		t.Fatalf("rotation kept key or addresses: %v %v -> %v %v", k0, a0, k1, a1)
	}
	if _, ok := reg[k0]; ok {
		t.Fatal("old key still registered")
	}
	if _, err := ks.Get("device-next"); err == nil {
		t.Fatal("pending key left behind after a completed rotation")
	}

	// Interrupted after the swap: the reply is lost.
	mode.Store(1)
	if err := d.ensureDevice(ctx, true); err == nil {
		t.Fatal("lost reply not reported")
	}
	mode.Store(0)
	if err := d.ensureDevice(ctx, false); err != nil {
		t.Fatal(err)
	}
	k2, a2 := d.p.DevicePublic, d.p.Addresses
	reg = registered()
	if k2 == k1 || reg[k2].IPv4 != a2[0] || a2[0] == a1[0] {
		t.Fatalf("interrupted rotation not finished: key %s, addresses %v, registered %+v", k2, a2, reg)
	}
	if key, _ := d.deviceKey(); key.PublicKey().String() != k2 {
		t.Fatal("stored device key does not match the registered one")
	}
	if len(reg) != 1 {
		t.Fatalf("recovery registered an extra device: %d devices", len(reg))
	}

	// Interrupted before the swap: the old key stays and keeps working.
	mode.Store(2)
	if err := d.ensureDevice(ctx, true); err == nil {
		t.Fatal("lost request not reported")
	}
	mode.Store(0)
	if err := d.ensureDevice(ctx, false); err != nil {
		t.Fatal(err)
	}
	if d.p.DevicePublic != k2 {
		t.Fatal("key changed although the control plane never saw the rotation")
	}
	if _, err := ks.Get("device-next"); err == nil {
		t.Fatal("abandoned pending key not removed")
	}
	if _, ok := registered()[k2]; !ok {
		t.Fatal("old key no longer registered")
	}
}
