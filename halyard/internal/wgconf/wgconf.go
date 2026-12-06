// Package wgconf is the client tunnel configuration: one interface, one peer.
// It parses standard wg-quick files (for importing a self-hosted server),
// validates everything before it reaches the OS, and renders the WireGuard
// userspace (UAPI) configuration. It never logs or serialises the private key.
package wgconf

import (
	"bufio"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"

	"golang.zx2c4.com/wireguard/wgctrl/wgtypes"
)

type Peer struct {
	PublicKey           wgtypes.Key
	PresharedKey        *wgtypes.Key
	Endpoint            string // host:port; resolved by the backend just before use
	AllowedIPs          []netip.Prefix
	PersistentKeepalive int
}

type Config struct {
	PrivateKey wgtypes.Key
	Addresses  []netip.Prefix
	DNS        []netip.Addr
	MTU        int
	Peer       Peer
}

// FullTunnel reports whether the peer carries all IPv4 and IPv6 traffic.
// The kill switch and leak protection rely on this.
func (c *Config) FullTunnel() (v4, v6 bool) {
	for _, p := range c.Peer.AllowedIPs {
		if p.Bits() == 0 {
			if p.Addr().Is4() {
				v4 = true
			} else {
				v6 = true
			}
		}
	}
	return
}

func (c *Config) Validate() error {
	var zero wgtypes.Key
	if c.PrivateKey == zero {
		return errors.New("missing private key")
	}
	if c.Peer.PublicKey == zero {
		return errors.New("missing peer public key")
	}
	if len(c.Addresses) == 0 {
		return errors.New("missing interface address")
	}
	for _, a := range c.Addresses {
		if !a.IsValid() {
			return fmt.Errorf("invalid address %v", a)
		}
	}
	if c.MTU != 0 && (c.MTU < 1280 || c.MTU > 1500) {
		return fmt.Errorf("MTU %d outside 1280-1500", c.MTU)
	}
	if c.Peer.Endpoint == "" {
		return errors.New("missing peer endpoint")
	}
	host, port, err := net.SplitHostPort(c.Peer.Endpoint)
	if err != nil || host == "" {
		return fmt.Errorf("invalid endpoint %q", c.Peer.Endpoint)
	}
	if p, err := strconv.Atoi(port); err != nil || p < 1 || p > 65535 {
		return fmt.Errorf("invalid endpoint port %q", port)
	}
	if len(c.Peer.AllowedIPs) == 0 {
		return errors.New("peer has no AllowedIPs")
	}
	if c.Peer.PersistentKeepalive < 0 || c.Peer.PersistentKeepalive > 65535 {
		return errors.New("invalid PersistentKeepalive")
	}
	for _, d := range c.DNS {
		if !d.IsValid() {
			return errors.New("invalid DNS server")
		}
	}
	return nil
}

// Parse reads a wg-quick style file with exactly one [Peer].
// PostUp/PreDown style script hooks are rejected: an imported file must not
// be able to run commands as the privileged daemon.
func Parse(text string) (*Config, error) {
	c := &Config{}
	section := ""
	peers := 0
	sc := bufio.NewScanner(strings.NewReader(text))
	line := 0
	for sc.Scan() {
		line++
		s := sc.Text()
		if i := strings.IndexByte(s, '#'); i >= 0 {
			s = s[:i]
		}
		s = strings.TrimSpace(s)
		if s == "" {
			continue
		}
		if strings.HasPrefix(s, "[") {
			section = strings.ToLower(strings.Trim(s, "[]"))
			if section == "peer" {
				peers++
				if peers > 1 {
					return nil, errors.New("only one [Peer] is supported")
				}
			} else if section != "interface" {
				return nil, fmt.Errorf("line %d: unknown section %q", line, s)
			}
			continue
		}
		k, v, ok := strings.Cut(s, "=")
		if !ok {
			return nil, fmt.Errorf("line %d: expected key = value", line)
		}
		k = strings.ToLower(strings.TrimSpace(k))
		v = strings.TrimSpace(v)
		var err error
		switch section + "." + k {
		case "interface.privatekey":
			c.PrivateKey, err = wgtypes.ParseKey(v)
		case "interface.address":
			for _, a := range splitList(v) {
				var p netip.Prefix
				if p, err = parsePrefix(a); err != nil {
					break
				}
				c.Addresses = append(c.Addresses, p)
			}
		case "interface.dns":
			for _, a := range splitList(v) {
				ip, perr := netip.ParseAddr(a)
				if perr != nil {
					return nil, fmt.Errorf("line %d: DNS search domains are not supported (%q)", line, a)
				}
				c.DNS = append(c.DNS, ip)
			}
		case "interface.mtu":
			c.MTU, err = strconv.Atoi(v)
		case "interface.listenport", "interface.table", "interface.fwmark", "interface.saveconfig":
			// Harmless for a client; ignored.
		case "interface.preup", "interface.postup", "interface.predown", "interface.postdown":
			return nil, fmt.Errorf("line %d: %s scripts are not allowed in imported configs", line, k)
		case "peer.publickey":
			c.Peer.PublicKey, err = wgtypes.ParseKey(v)
		case "peer.presharedkey":
			var psk wgtypes.Key
			psk, err = wgtypes.ParseKey(v)
			c.Peer.PresharedKey = &psk
		case "peer.endpoint":
			c.Peer.Endpoint = v
		case "peer.allowedips":
			for _, a := range splitList(v) {
				var p netip.Prefix
				if p, err = netip.ParsePrefix(a); err != nil {
					break
				}
				c.Peer.AllowedIPs = append(c.Peer.AllowedIPs, p.Masked())
			}
		case "peer.persistentkeepalive":
			if v == "off" {
				v = "0"
			}
			c.Peer.PersistentKeepalive, err = strconv.Atoi(v)
		default:
			return nil, fmt.Errorf("line %d: unknown key %q", line, k)
		}
		if err != nil {
			return nil, fmt.Errorf("line %d: %s: %v", line, k, err)
		}
	}
	if peers == 0 {
		return nil, errors.New("no [Peer] section")
	}
	return c, c.Validate()
}

func splitList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func parsePrefix(s string) (netip.Prefix, error) {
	if strings.Contains(s, "/") {
		return netip.ParsePrefix(s)
	}
	a, err := netip.ParseAddr(s)
	if err != nil {
		return netip.Prefix{}, err
	}
	return netip.PrefixFrom(a, a.BitLen()), nil
}

// UAPI renders the configuration for wireguard-go's IpcSet, with the endpoint
// already resolved to an address.
func (c *Config) UAPI(endpoint netip.AddrPort) string {
	var b strings.Builder
	fmt.Fprintf(&b, "private_key=%s\nreplace_peers=true\n", hex.EncodeToString(c.PrivateKey[:]))
	fmt.Fprintf(&b, "public_key=%s\n", hex.EncodeToString(c.Peer.PublicKey[:]))
	if c.Peer.PresharedKey != nil {
		fmt.Fprintf(&b, "preshared_key=%s\n", hex.EncodeToString(c.Peer.PresharedKey[:]))
	}
	fmt.Fprintf(&b, "endpoint=%s\n", endpoint)
	fmt.Fprintf(&b, "persistent_keepalive_interval=%d\nreplace_allowed_ips=true\n", c.Peer.PersistentKeepalive)
	for _, p := range c.Peer.AllowedIPs {
		fmt.Fprintf(&b, "allowed_ip=%s\n", p)
	}
	return b.String()
}

// String is deliberately redacted so a Config can never leak a key into a log.
func (c *Config) String() string {
	return fmt.Sprintf("wgconf{peer=%s endpoint=%s addrs=%v dns=%v}", c.Peer.PublicKey, c.Peer.Endpoint, c.Addresses, c.DNS)
}
