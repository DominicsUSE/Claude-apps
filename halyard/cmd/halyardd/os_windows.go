//go:build windows

package main

import (
	"context"
	"fmt"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/release"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/tunnel"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/wfpguard"
)

const serviceName = "HalyardDaemon"

func defaultStateDir() string {
	pd, err := windows.KnownFolderPath(windows.FOLDERID_ProgramData, 0)
	if err != nil {
		pd = `C:\ProgramData`
	}
	return filepath.Join(pd, "Halyard")
}

func signalContext() (context.Context, context.CancelFunc) {
	return signal.NotifyContext(context.Background(), os.Interrupt)
}

// platformMain handles the Windows-only entry points:
//
//	halyardd.exe /tunnelservice <conf>  started by SCM for the tunnel
//	halyardd.exe install | uninstall    used by the installer
//	halyardd.exe install-config FILE    used by the installer: halyard.json
//	halyardd.exe recover                removes the persistent kill switch
//	(started by SCM)                     the daemon service itself
func platformMain() (bool, error) {
	if len(os.Args) == 3 && os.Args[1] == "/tunnelservice" {
		return true, tunnel.RunTunnelService(os.Args[2])
	}
	if len(os.Args) == 3 && os.Args[1] == "install-config" {
		return true, installConfig(os.Args[2])
	}
	if len(os.Args) == 2 {
		switch os.Args[1] {
		case "install":
			return true, install()
		case "uninstall":
			return true, uninstall()
		case "recover":
			// The way out when the kill switch blocks traffic and the app
			// cannot lift it. Needs an elevated prompt. A running service
			// set to "Always" keeps its own block, so it is stopped first
			// (it starts again at the next boot).
			if m, err := mgr.Connect(); err == nil {
				stopServices(m, false)
				m.Disconnect()
			}
			if err := wfpguard.Remove(); err != nil {
				return true, err
			}
			fmt.Println("Halyard's service was stopped and its persistent kill switch removed. Traffic is no longer protected.")
			fmt.Println("The service starts again with Windows; change the kill switch setting in the app before restarting.")
			return true, nil
		}
	}
	if is, err := svc.IsWindowsService(); err == nil && is {
		return true, svc.Run(serviceName, &service{})
	}
	return false, nil
}

type service struct{}

func (s *service) Execute(args []string, r <-chan svc.ChangeRequest, changes chan<- svc.Status) (bool, uint32) {
	changes <- svc.Status{State: svc.StartPending}
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan error, 1)
	go func() { done <- run(ctx, defaultStateDir(), "", "", "", "") }()
	changes <- svc.Status{State: svc.Running, Accepts: svc.AcceptStop | svc.AcceptShutdown}
	for {
		select {
		case c := <-r:
			switch c.Cmd {
			case svc.Interrogate:
				changes <- c.CurrentStatus
			case svc.Stop, svc.Shutdown:
				changes <- svc.Status{State: svc.StopPending}
				cancel()
				select {
				case <-done:
				case <-time.After(20 * time.Second):
				}
				return false, 0
			}
		case err := <-done:
			cancel()
			if err != nil {
				return true, 1
			}
			return false, 0
		}
	}
}

// checkDowngrade refuses to install a version older than the newest one
// installed before on this computer (an old release may have known holes).
// HALYARD_ALLOW_DOWNGRADE=1 overrides it deliberately.
func checkDowngrade() error {
	rec := filepath.Join(defaultStateDir(), "installed-version")
	prev, err := os.ReadFile(rec)
	if err != nil || !trustedFile(rec) || os.Getenv("HALYARD_ALLOW_DOWNGRADE") == "1" {
		return nil
	}
	c, err := release.Compare(version, strings.TrimSpace(string(prev)))
	if err != nil {
		return nil // a development build ("dev"): nothing to compare
	}
	if c < 0 {
		return fmt.Errorf("version %s is older than %s, installed before; refusing to downgrade (set HALYARD_ALLOW_DOWNGRADE=1 to force)", version, strings.TrimSpace(string(prev)))
	}
	return nil
}

func recordVersion() {
	if _, err := release.ParseVersion(version); err != nil {
		return
	}
	os.MkdirAll(defaultStateDir(), 0o700)
	os.WriteFile(filepath.Join(defaultStateDir(), "installed-version"), []byte(version+"\n"), 0o600)
}

func install() error {
	// The state folder may have been created (or made a junction) by an
	// ordinary user before installation: secure it before reading or
	// writing anything in it (red team C2-2).
	if err := secureStateDir(defaultStateDir()); err != nil {
		return fmt.Errorf("state folder: %w", err)
	}
	if err := removeUntrusted(defaultStateDir(), func(f string, a ...any) { fmt.Printf(f+"\n", a...) }); err != nil {
		return err
	}
	if err := checkDowngrade(); err != nil {
		return err
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	m, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer m.Disconnect()
	if s, err := m.OpenService(serviceName); err == nil {
		s.Control(svc.Stop)
		time.Sleep(2 * time.Second)
		s.Delete()
		s.Close()
		time.Sleep(time.Second)
	}
	s, err := m.CreateService(serviceName, exe, mgr.Config{
		DisplayName:  "Halyard VPN",
		Description:  "Manages the Halyard VPN tunnel, kill switch and device keys.",
		StartType:    mgr.StartAutomatic,
		ServiceType:  windows.SERVICE_WIN32_OWN_PROCESS,
		ErrorControl: mgr.ErrorNormal,
		Dependencies: []string{"Nsi", "TcpIp", "BFE"},
		SidType:      windows.SERVICE_SID_TYPE_UNRESTRICTED,
	})
	if err != nil {
		return fmt.Errorf("create service: %w", err)
	}
	defer s.Close()
	// Restart quickly after a crash so the kill switch block is reapplied.
	s.SetRecoveryActions([]mgr.RecoveryAction{
		{Type: mgr.ServiceRestart, Delay: time.Second},
		{Type: mgr.ServiceRestart, Delay: 2 * time.Second},
		{Type: mgr.ServiceRestart, Delay: 5 * time.Second},
	}, 60)
	recordVersion()
	return s.Start()
}

func uninstall() error {
	m, err := mgr.Connect()
	if err != nil {
		return err
	}
	defer m.Disconnect()
	stopServices(m, true)
	// Uninstalling must not leave the computer offline.
	return wfpguard.Remove()
}

// stopServices stops the Halyard service and its tunnel service, waiting
// up to 30 seconds each, and deletes them if asked.
func stopServices(m *mgr.Mgr, del bool) {
	for _, name := range []string{serviceName, `WireGuardTunnel$Halyard`} {
		s, err := m.OpenService(name)
		if err != nil {
			continue
		}
		s.Control(svc.Stop)
		for i := 0; i < 150; i++ {
			st, err := s.Query()
			if err != nil || st.State == svc.Stopped {
				break
			}
			time.Sleep(200 * time.Millisecond)
		}
		if del {
			s.Delete()
		}
		s.Close()
	}
}

// installConfig puts the deployment's halyard.json into the state folder.
// The folder is secured first (owner, ACL, no junction, planted entries
// removed), so the file is created fresh with the folder's ACL: an ordinary
// user who made C:\ProgramData\Halyard before installation can neither
// redirect the copy nor keep write access to it.
func installConfig(src string) error {
	b, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	dir := defaultStateDir()
	if err := secureStateDir(dir); err != nil {
		return err
	}
	if err := removeUntrusted(dir, func(f string, a ...any) { fmt.Printf(f+"\n", a...) }); err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, "halyard.json.*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if _, err := f.Write(b); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	if !trustedFile(f.Name()) {
		return fmt.Errorf("%s is writable by ordinary users after securing the folder", f.Name())
	}
	return os.Rename(f.Name(), filepath.Join(dir, "halyard.json"))
}
