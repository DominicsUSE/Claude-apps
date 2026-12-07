//go:build windows

package tunnel

import (
	"os"
	"path/filepath"
	"testing"

	"golang.zx2c4.com/wireguard/windows/conf"
)

// The tunnel configuration can be saved in a fresh state folder: the
// library only creates <root>\Configurations, so New must create the root
// (red team C2-3; before, every connection on Windows failed here).
func TestTunnelConfigSavesInFreshStateDir(t *testing.T) {
	state := t.TempDir()
	if _, err := New(state); err != nil {
		t.Fatal(err)
	}
	root := filepath.Join(state, "tunnel")
	if st, err := os.Stat(root); err != nil || !st.IsDir() {
		t.Fatalf("tunnel folder not created: %v", err)
	}
	k, err := conf.NewPrivateKey()
	if err != nil {
		t.Fatal(err)
	}
	c := &conf.Config{Name: "halyardtest"}
	c.Interface.PrivateKey = *k
	if err := c.Save(true); err != nil {
		t.Fatalf("save tunnel config: %v", err)
	}
	defer conf.DeleteName(c.Name)
	p, err := c.Path()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(p); err != nil {
		t.Fatalf("saved config missing: %v", err)
	}
}
