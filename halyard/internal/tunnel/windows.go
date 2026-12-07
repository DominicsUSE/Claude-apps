//go:build windows

package tunnel

import (
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"time"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
	"golang.zx2c4.com/wireguard/windows/conf"
	"golang.zx2c4.com/wireguard/windows/driver"
	"golang.zx2c4.com/wireguard/windows/tunnel"
	"golang.zx2c4.com/wireguard/windows/tunnel/firewall"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/wfpguard"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wgconf"
)

// Windows backend. Rather than re-implementing the hardest parts, it uses the
// code the official WireGuard for Windows client runs, as an embedded tunnel
// service (the documented "embeddable-dll-service" design):
//
//   - WireGuardNT (wireguard.dll, kernel driver) carries the traffic.
//   - The tunnel service enables WireGuard's WFP firewall *before* the adapter
//     comes up: with a full tunnel it blocks every packet that is not on the
//     tunnel interface, restricts DNS to the tunnel's DNS servers and blocks
//     IPv6 outside the tunnel. That is the kill switch while connected.
//   - The config file is DPAPI-encrypted by the conf package.
//
// The daemon adds the "blocked" state on top: when the kill switch must hold
// with no tunnel running (between servers, after a failure, or permanently if
// the user chose so), it opens its own WFP session that blocks all traffic
// except loopback, DHCP, neighbour discovery and the daemon itself.
//
// With the kill switch on "always" the daemon also installs the persistent
// guard (internal/wfpguard): WFP filters stored by the Base Filtering Engine
// that block everything but loopback, DHCP, neighbour discovery and the two
// Halyard services, at boot, after a crash and with the service stopped.
// While connected, permits for the tunnel adapter are added to the guard's
// sublayer in a dynamic session, so they vanish if the daemon dies.
// With "on", the blocked state is the dynamic session only: it lasts as long
// as the daemon process.

type winBackend struct {
	mu       sync.Mutex
	exe      string
	blocking bool
	up       bool
	guard    bool // persistent guard wanted
	tunPerm  *wfpguard.Tunnel
}

func (b *winBackend) SetPersistent(on bool) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if on {
		if err := wfpguard.Install(); err != nil {
			return fmt.Errorf("persistent kill switch: %w", err)
		}
		b.guard = true
		if b.up && b.tunPerm == nil {
			return b.permitTunnelLocked()
		}
		return nil
	}
	b.tunPerm.Close()
	b.tunPerm = nil
	b.guard = false
	return wfpguard.Remove()
}

func (b *winBackend) permitTunnelLocked() error {
	a, err := driver.OpenAdapter(InterfaceName)
	if err != nil {
		return fmt.Errorf("tunnel adapter: %w", err)
	}
	luid := a.LUID()
	a.Close()
	t, err := wfpguard.PermitTunnel(uint64(luid))
	if err != nil {
		return fmt.Errorf("permit tunnel through the persistent kill switch: %w", err)
	}
	b.tunPerm = t
	return nil
}

func New(stateDir string) (Backend, error) {
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	root := filepath.Join(stateDir, "tunnel")
	if err := secureTunnelDir(root); err != nil {
		return nil, fmt.Errorf("tunnel folder: %w", err)
	}
	conf.PresetRootDirectory(root)
	tunnel.UseFixedGUIDInsteadOfDeterministic = true
	removeTunnelLog()
	return &winBackend{exe: exe}, nil
}

// The tunnel folder holds the encrypted tunnel configuration and the tunnel
// service's log. Only SYSTEM and Administrators may open it: it must not
// inherit the state folder's read access for users. The library only
// creates the Configurations folder below it, never the folder itself.
const tunnelDirSDDL = "D:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)"

func secureTunnelDir(dir string) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	if st, err := os.Lstat(dir); err != nil || st.Mode()&(os.ModeSymlink|os.ModeIrregular) != 0 || !st.IsDir() {
		return fmt.Errorf("%s is not a plain folder", dir)
	}
	sd, err := windows.SecurityDescriptorFromString(tunnelDirSDDL)
	if err != nil {
		return err
	}
	dacl, _, err := sd.DACL()
	if err != nil {
		return err
	}
	return windows.SetNamedSecurityInfo(dir, windows.SE_FILE_OBJECT,
		windows.DACL_SECURITY_INFORMATION|windows.PROTECTED_DACL_SECURITY_INFORMATION, nil, nil, dacl, nil)
}

// removeTunnelLog deletes the tunnel service's ring log (log.bin), which
// records tunnel start and stop times and server endpoints and would
// otherwise stay on disk across reboots. It exists only while connected;
// while the tunnel service runs the file is in use and deletion fails, so
// this is called after the service stops and at start-up.
func removeTunnelLog() {
	if p, err := conf.LogFile(false); err == nil {
		os.Remove(p)
	}
}

// RunTunnelService is the entry point when the executable is started by the
// service manager as the tunnel service (see cmd/halyardd).
func RunTunnelService(confPath string) error {
	conf.PresetRootDirectory(filepath.Dir(filepath.Dir(confPath)))
	tunnel.UseFixedGUIDInsteadOfDeterministic = true
	return tunnel.Run(confPath)
}

func serviceName() string {
	n, _ := conf.ServiceNameOfTunnel(InterfaceName)
	return n
}

func (b *winBackend) Up(cfg *wgconf.Config, ep netip.AddrPort, opts Options) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if err := cfg.Validate(); err != nil {
		return err
	}
	v4, v6 := cfg.FullTunnel()
	if !v4 || !v6 {
		return errors.New("Windows requires a full IPv4+IPv6 tunnel (that is what enables the WFP kill switch)")
	}
	if opts.AllowLAN || len(opts.Exclude) > 0 {
		return errors.New("LAN access and IP exclusions are not supported on Windows yet")
	}
	c := &conf.Config{Name: InterfaceName}
	copy(c.Interface.PrivateKey[:], cfg.PrivateKey[:])
	c.Interface.Addresses = cfg.Addresses
	c.Interface.DNS = cfg.DNS
	c.Interface.MTU = uint16(cfg.MTU)
	p := conf.Peer{AllowedIPs: cfg.Peer.AllowedIPs, PersistentKeepalive: uint16(cfg.Peer.PersistentKeepalive)}
	copy(p.PublicKey[:], cfg.Peer.PublicKey[:])
	if cfg.Peer.PresharedKey != nil {
		copy(p.PresharedKey[:], cfg.Peer.PresharedKey[:])
	}
	p.Endpoint = conf.Endpoint{Host: ep.Addr().String(), Port: ep.Port()}
	c.Peers = []conf.Peer{p}
	if err := c.Save(true); err != nil {
		return fmt.Errorf("save tunnel config: %w", err)
	}
	path, err := c.Path()
	if err != nil {
		return err
	}

	m, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer m.Disconnect()
	removeService(m)
	s, err := m.CreateService(serviceName(), b.exe, mgr.Config{
		ServiceType:  windows.SERVICE_WIN32_OWN_PROCESS,
		StartType:    mgr.StartManual,
		ErrorControl: mgr.ErrorNormal,
		Dependencies: []string{"Nsi", "TcpIp"},
		DisplayName:  "Halyard VPN tunnel",
		SidType:      windows.SERVICE_SID_TYPE_UNRESTRICTED,
	}, "/tunnelservice", path)
	if err != nil {
		return fmt.Errorf("create tunnel service: %w", err)
	}
	defer s.Close()
	if err := s.Start(); err != nil {
		return fmt.Errorf("start tunnel service: %w", err)
	}
	deadline := time.Now().Add(20 * time.Second)
	for {
		st, err := s.Query()
		if err != nil {
			return err
		}
		if st.State == svc.Running {
			break
		}
		if st.State == svc.Stopped {
			return fmt.Errorf("tunnel service stopped (exit code %d, service code %d)", st.Win32ExitCode, st.ServiceSpecificExitCode)
		}
		if time.Now().After(deadline) {
			return errors.New("tunnel service did not start in 20s")
		}
		time.Sleep(100 * time.Millisecond)
	}
	// The persistent guard blocks the new adapter too until it is permitted.
	if b.guard || wfpguard.Installed() {
		b.guard = true
		if err := b.permitTunnelLocked(); err != nil {
			removeService(m)
			return err
		}
	}
	// The tunnel's own firewall is active now; hand over from the blocked state.
	if b.blocking {
		firewall.DisableFirewall()
		b.blocking = false
	}
	b.up = true
	return nil
}

func removeService(m *mgr.Mgr) {
	s, err := m.OpenService(serviceName())
	if err != nil {
		return
	}
	defer s.Close()
	s.Control(svc.Stop)
	for i := 0; i < 100; i++ {
		st, err := s.Query()
		if err != nil || st.State == svc.Stopped {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	s.Delete()
}

func (b *winBackend) Down() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	m, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer m.Disconnect()
	removeService(m)
	conf.DeleteName(InterfaceName)
	removeTunnelLog()
	b.tunPerm.Close()
	b.tunPerm = nil
	b.up = false
	return nil
}

func (b *winBackend) Stats() (Stats, error) {
	var s Stats
	a, err := driver.OpenAdapter(InterfaceName)
	if err != nil {
		return s, err
	}
	defer a.Close()
	c, err := a.Configuration()
	if err != nil {
		return s, err
	}
	if c.PeerCount == 0 {
		return s, nil
	}
	p := c.FirstPeer()
	s.RxBytes, s.TxBytes = p.RxBytes, p.TxBytes
	if p.LastHandshake > 0 {
		// FILETIME: 100ns intervals since 1601-01-01.
		s.LastHandshake = time.Unix(0, int64(p.LastHandshake-116444736000000000)*100)
	}
	return s, nil
}

func (b *winBackend) Block(r BlockRules) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if r.AllowLAN {
		return errors.New("LAN access in the blocked state is not supported on Windows yet")
	}
	if b.blocking {
		return nil
	}
	// LUID 0 matches no interface: everything but loopback, DHCP, ND and this
	// process (the daemon, which must reach VPN servers) is blocked.
	if err := firewall.EnableFirewall(0, false, nil); err != nil {
		return err
	}
	b.blocking = true
	return nil
}

func (b *winBackend) Unblock() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	firewall.DisableFirewall()
	b.blocking = false
	return nil
}

func (b *winBackend) Protections() Protections {
	b.mu.Lock()
	defer b.mu.Unlock()
	p := Protections{Blocking: b.blocking || (!b.up && wfpguard.Installed())}
	m, err := mgr.Connect()
	if err != nil {
		return p
	}
	defer m.Disconnect()
	if s, err := m.OpenService(serviceName()); err == nil {
		if st, err := s.Query(); err == nil && st.State == svc.Running {
			// The tunnel service only runs with its WFP firewall enabled (it
			// fails to start otherwise) and Up only accepts full tunnels.
			p.KillSwitch, p.DNSProtected, p.IPv6Blocked = true, true, true
		}
		s.Close()
	}
	return p
}

func RecoverAfterCrash(stateDir string) {}
