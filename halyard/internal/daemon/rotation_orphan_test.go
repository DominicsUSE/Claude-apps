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

// A rotation whose reply was lost leaves "device-next" pending. If the
// control plane cannot be asked about it on the next attempt (rate limit,
// network), a new rotation must not start: it would overwrite the pending
// key, find the old key gone (404) and register a new device, leaving the
// swapped-in key as an orphan that takes a device slot for good.
func TestInterruptedRotationNoOrphan(t *testing.T) {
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
		if r.Method == "GET" && r.URL.Path == "/v1/devices" && mode.Load() == 3 {
			http.Error(w, `{"error":"rate limited"}`, http.StatusTooManyRequests)
			return
		}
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

	mode.Store(1)
	if err := d.ensureDevice(ctx, true); err == nil {
		t.Fatal("lost reply not reported")
	}
	mode.Store(3)
	if err := d.ensureDevice(ctx, true); err == nil {
		t.Error("a new rotation was reported done while an earlier one could not be checked")
	}
	mode.Store(0)
	if reg := registered(); len(reg) != 1 {
		t.Fatalf("orphan device left on the account: %d devices", len(reg))
	}
	// Once the control plane answers, the interrupted rotation is finished
	// and the device is the one registered key.
	if err := d.ensureDevice(ctx, false); err != nil {
		t.Fatal(err)
	}
	if _, ok := registered()[d.p.DevicePublic]; !ok || len(registered()) != 1 {
		t.Fatal("device key not the registered one after recovery")
	}
}
