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
// Limitation (documented): the blocked state lives in a dynamic WFP session,
// so it lasts as long as the daemon process. The service restarts itself
// within seconds after a crash and reapplies it, and it is applied at boot
// when the service starts, but there is a short window at boot and after a
// crash. Persistent/boot-time WFP filters are on the roadmap.

type winBackend struct {
	mu       sync.Mutex
	exe      string
	blocking bool
	up       bool
}

func New(stateDir string) (Backend, error) {
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	conf.PresetRootDirectory(filepath.Join(stateDir, "tunnel"))
	tunnel.UseFixedGUIDInsteadOfDeterministic = true
	return &winBackend{exe: exe}, nil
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
	p := Protections{Blocking: b.blocking}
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
