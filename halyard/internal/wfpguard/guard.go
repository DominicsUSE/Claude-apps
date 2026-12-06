//go:build windows

// Package wfpguard keeps Halyard's kill switch in force when no Halyard
// process is running: persistent Windows Filtering Platform (WFP) filters
// that block all traffic except loopback, DHCP, neighbour discovery and the
// Halyard services themselves. Persistent filters are stored by the Base
// Filtering Engine (BFE) and restored when it starts at boot, before the
// Halyard service runs, and they stay when the service stops or crashes.
//
// The filter code (rules.go, helpers.go, types_*.go, zsyscall_windows.go)
// is WireGuard for Windows' tunnel/firewall package (MIT licence, notices
// kept), changed to add filters with the PERSISTENT flag and fixed keys so
// they can be found and removed again, and to permit Halyard's two
// services by service SID instead of the current process.
//
// What this does not cover: traffic before BFE starts at boot (Windows' own
// boot-time behaviour, which Halyard does not change or verify), and an
// administrator, who can always delete these filters.
package wfpguard

import (
	"errors"
	"fmt"
	"unsafe"

	"golang.org/x/sys/windows"
)

// Fixed identities: the guard is found and removed by these, also by a
// later version or the uninstaller.
var (
	providerKey = windows.GUID{Data1: 0x5a1e7a0d, Data2: 0x48b6, Data3: 0x4c1e, Data4: [8]byte{0x9d, 0x2b, 0x48, 0x61, 0x6c, 0x79, 0x61, 0x00}}
	sublayerKey = windows.GUID{Data1: 0x5a1e7a0d, Data2: 0x48b6, Data3: 0x4c1e, Data4: [8]byte{0x9d, 0x2b, 0x48, 0x61, 0x6c, 0x79, 0x61, 0x01}}
)

// Services whose processes may use the network while the guard is up.
var Services = []string{"HalyardDaemon", `WireGuardTunnel$Halyard`}

const maxFilters = 64

const cFWPM_PROVIDER_FLAG_PERSISTENT = 0x00000001 // FWPM_PROVIDER_FLAG_PERSISTENT in fwpmtypes.h

// filterKey numbers the persistent filters 0..maxFilters-1.
func filterKey(i int) windows.GUID {
	g := providerKey
	g.Data4[6], g.Data4[7] = 0xf0, byte(i) // #nosec G115 -- i < maxFilters
	return g
}

// decorate, when set, adjusts each filter before it is added.
var decorate func(*wtFwpmFilter0)

func fwpmFilterAdd0(h uintptr, f *wtFwpmFilter0, sd uintptr, id *uint64) error {
	if decorate != nil {
		decorate(f)
	}
	return fwpmFilterAdd0Raw(h, f, sd, id)
}

type baseObjects struct {
	provider windows.GUID
	filters  windows.GUID
}

type wfpObjectInstaller func(uintptr) error

func openSession(dynamic bool) (uintptr, error) {
	dd, err := createWtFwpmDisplayData0("Halyard", "Halyard kill switch")
	if err != nil {
		return 0, err
	}
	s := wtFwpmSession0{displayData: *dd, txnWaitTimeoutInMSec: windows.INFINITE}
	if dynamic {
		s.flags = cFWPM_SESSION_FLAG_DYNAMIC
	}
	var h uintptr
	if err := fwpmEngineOpen0(nil, cRPC_C_AUTHN_WINNT, nil, &s, unsafe.Pointer(&h)); err != nil {
		return 0, wrapErr(err)
	}
	return h, nil
}

// Install puts the persistent guard in place, replacing an older one in the
// same transaction so there is no moment without it.
func Install() error {
	h, err := openSession(false)
	if err != nil {
		return err
	}
	defer fwpmEngineClose0(h)
	n := 0
	decorate = func(f *wtFwpmFilter0) {
		f.flags |= cFWPM_FILTER_FLAG_PERSISTENT
		f.filterKey = filterKey(n)
		n++
	}
	defer func() { decorate = nil }()
	return runTransaction(h, func(h uintptr) error {
		if err := removeIn(h); err != nil {
			return err
		}
		pd, err := createWtFwpmDisplayData0("Halyard", "Halyard VPN kill switch")
		if err != nil {
			return err
		}
		if err := fwpmProviderAdd0(h, &wtFwpmProvider0{providerKey: providerKey, displayData: *pd, flags: cFWPM_PROVIDER_FLAG_PERSISTENT}, 0); err != nil {
			return wrapErr(err)
		}
		sd, err := createWtFwpmDisplayData0("Halyard kill switch", "Blocks traffic outside the VPN, also when Halyard is not running")
		if err != nil {
			return err
		}
		if err := fwpmSubLayerAdd0(h, &wtFwpmSublayer0{subLayerKey: sublayerKey, displayData: *sd, flags: cFWPM_SUBLAYER_FLAG_PERSISTENT,
			providerKey: &providerKey, weight: 0xfffe}, 0); err != nil {
			return wrapErr(err)
		}
		bo := &baseObjects{provider: providerKey, filters: sublayerKey}
		for _, add := range []func() error{
			func() error { return permitHalyardServices(h, bo, 15) },
			func() error { return permitLoopback(h, bo, 13) },
			func() error { return permitDHCPIPv4(h, bo, 12) },
			func() error { return permitDHCPIPv6(h, bo, 12) },
			func() error { return permitNdp(h, bo, 12) },
			func() error { return blockAll(h, bo, 0) },
		} {
			if err := add(); err != nil {
				return err
			}
		}
		if n > maxFilters {
			return fmt.Errorf("wfpguard: %d filters, more than the %d keys reserved", n, maxFilters)
		}
		return nil
	})
}

// Remove deletes the persistent guard. Missing pieces are not an error.
func Remove() error {
	h, err := openSession(false)
	if err != nil {
		return err
	}
	defer fwpmEngineClose0(h)
	return runTransaction(h, removeIn)
}

const (
	fwpEFilterNotFound   = 0x80320003
	fwpEProviderNotFound = 0x80320005
	fwpESublayerNotFound = 0x80320007
)

func removeIn(h uintptr) error {
	for i := 0; i < maxFilters; i++ {
		k := filterKey(i)
		if err := fwpmFilterDeleteByKey0(h, &k); err != nil && !isErr(err, fwpEFilterNotFound) {
			return fmt.Errorf("wfpguard: delete filter %d: %w", i, err)
		}
	}
	// Fails if anything (a dynamic tunnel permit) still uses the sublayer:
	// the caller must clear it first.
	if err := fwpmSubLayerDeleteByKey0(h, &sublayerKey); err != nil && !isErr(err, fwpESublayerNotFound) {
		return fmt.Errorf("wfpguard: delete sublayer: %w", err)
	}
	if err := fwpmProviderDeleteByKey0(h, &providerKey); err != nil && !isErr(err, fwpEProviderNotFound) {
		return fmt.Errorf("wfpguard: delete provider: %w", err)
	}
	return nil
}

func isErr(err error, code uint32) bool {
	var e windows.Errno
	return errors.As(err, &e) && uint32(e) == code
}

// Installed reports whether the guard's block filter is present, as stored
// by WFP (not as remembered by Halyard).
func Installed() bool {
	h, err := openSession(false)
	if err != nil {
		return false
	}
	defer fwpmEngineClose0(h)
	// All filters are added in one transaction: one present means all are.
	for i := 0; i < maxFilters; i++ {
		k := filterKey(i)
		var f unsafe.Pointer
		if fwpmFilterGetByKey0(h, &k, &f) == nil {
			fwpmFreeMemory0(unsafe.Pointer(&f))
			return true
		}
	}
	return false
}

// Tunnel holds the dynamic permits for the tunnel adapter while connected.
// They live in the guard's sublayer (a permit in another sublayer cannot
// lift a block in this one) and vanish with the session, so a crashed
// daemon leaves only the block.
type Tunnel struct{ h uintptr }

func PermitTunnel(luid uint64) (*Tunnel, error) {
	h, err := openSession(true)
	if err != nil {
		return nil, err
	}
	err = runTransaction(h, func(h uintptr) error {
		return permitTunInterface(h, &baseObjects{provider: providerKey, filters: sublayerKey}, 12, luid)
	})
	if err != nil {
		fwpmEngineClose0(h)
		return nil, err
	}
	return &Tunnel{h}, nil
}

func (t *Tunnel) Close() {
	if t != nil && t.h != 0 {
		fwpmEngineClose0(t.h)
		t.h = 0
	}
}

// halyardServicesSD lets processes running as either Halyard service match
// the permit filter.
func halyardServicesSD() (*windows.SECURITY_DESCRIPTOR, error) {
	var access []windows.EXPLICIT_ACCESS
	for _, s := range Services {
		sid, err := windows.StringToSid(ServiceSID(s))
		if err != nil {
			return nil, err
		}
		access = append(access, windows.EXPLICIT_ACCESS{
			AccessPermissions: cFWP_ACTRL_MATCH_FILTER,
			AccessMode:        windows.GRANT_ACCESS,
			Trustee: windows.TRUSTEE{TrusteeForm: windows.TRUSTEE_IS_SID, TrusteeType: windows.TRUSTEE_IS_WELL_KNOWN_GROUP,
				TrusteeValue: windows.TrusteeValueFromSID(sid)},
		})
	}
	dacl, err := windows.ACLFromEntries(access, nil)
	if err != nil {
		return nil, err
	}
	sd, err := windows.NewSecurityDescriptor()
	if err != nil {
		return nil, err
	}
	if err := sd.SetDACL(dacl, true, false); err != nil {
		return nil, err
	}
	return sd.ToSelfRelative()
}
