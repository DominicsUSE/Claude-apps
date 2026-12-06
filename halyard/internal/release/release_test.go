package release

import (
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestCompare(t *testing.T) {
	for _, c := range []struct {
		a, b string
		want int
	}{{"0.1.0", "0.1.0+abc", 0}, {"0.2.0", "0.10.0", -1}, {"1.0.0", "0.99.99", 1}, {"0.1.1", "0.1.0", 1}} {
		if got, err := Compare(c.a, c.b); err != nil || got != c.want {
			t.Errorf("Compare(%s,%s) = %d %v", c.a, c.b, got, err)
		}
	}
	for _, bad := range []string{"", "1.0", "v1.0.0", "1.0.0-rc1", "1.0.0.0"} {
		if _, err := Compare(bad, "1.0.0"); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}

func TestVerify(t *testing.T) {
	pub, priv, _ := ed25519.GenerateKey(nil)
	_, other, _ := ed25519.GenerateKey(nil)
	dir := t.TempDir()
	exe := filepath.Join(dir, "Halyard-VPN-Setup-0.2.0.exe")
	os.WriteFile(exe, []byte("installer"), 0o600)
	sum := sha256.Sum256([]byte("installer"))
	m := Manifest{Product: "halyard-windows", Version: "0.2.0", IssuedAt: time.Now().Unix(), Files: map[string]string{filepath.Base(exe): hex.EncodeToString(sum[:])}}
	s, err := Sign(m, priv)
	if err != nil {
		t.Fatal(err)
	}
	keys := []ed25519.PublicKey{pub}
	now := time.Now()

	got, err := Verify(s, keys, "halyard-windows", "0.1.5", now)
	if err != nil {
		t.Fatal(err)
	}
	if err := got.CheckFile(filepath.Base(exe), exe); err != nil {
		t.Fatal(err)
	}

	// Signed by a key that is not pinned (a compromised CI's own key).
	forged, _ := Sign(m, other)
	if _, err := Verify(forged, keys, "halyard-windows", "", now); !errors.Is(err, ErrSignature) {
		t.Errorf("unpinned key: %v", err)
	}
	// Tampered manifest.
	t2 := *s
	t2.Data = t2.Data[:len(t2.Data)-4] + "AAAA"
	if _, err := Verify(&t2, keys, "halyard-windows", "", now); err == nil {
		t.Error("tampered manifest accepted")
	}
	// Downgrade.
	if _, err := Verify(s, keys, "halyard-windows", "0.3.0", now); !errors.Is(err, ErrDowngrade) {
		t.Errorf("downgrade: %v", err)
	}
	// Another product.
	if _, err := Verify(s, keys, "halyard-linux", "", now); !errors.Is(err, ErrProduct) {
		t.Errorf("product: %v", err)
	}
	// File replaced after signing.
	os.WriteFile(exe, []byte("trojan"), 0o600)
	if err := got.CheckFile(filepath.Base(exe), exe); err == nil {
		t.Error("replaced file accepted")
	}
	if err := got.CheckFile("other.exe", exe); err == nil {
		t.Error("file not in the manifest accepted")
	}
	// File names are bare names, never paths.
	if _, err := Sign(Manifest{Product: "x", Version: "1.0.0", Files: map[string]string{"a/b": hex.EncodeToString(sum[:])}}, priv); err == nil {
		t.Error("path in file name accepted")
	}
}
