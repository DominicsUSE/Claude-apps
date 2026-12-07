package daemon

import (
	"net/netip"
	"regexp"
)

var (
	// URLs: a *url.Error quotes the whole request URL, which for device
	// calls carries the device's public key.
	reURL = regexp.MustCompile(`[A-Za-z][A-Za-z0-9+.-]*://[^\s"]+`)
	// WireGuard keys: 32 bytes in standard base64 (44 characters ending in
	// '='), also percent-encoded as they appear in a request path.
	reKey = regexp.MustCompile(`(?:[A-Za-z0-9+/]|%2[BbFf]){43}(?:=|%3[Dd])`)
	// Address candidates; each is checked with netip so times ("15:04:05")
	// and version numbers stay.
	reAddr = regexp.MustCompile(`[0-9A-Fa-f]*[.:][0-9A-Fa-f.:]*[0-9A-Fa-f]+(?:%[0-9A-Za-z]+)?`)
)

// redactLog removes what would identify the device or the user's networks
// from a diagnostic log line: URLs, WireGuard keys and IP addresses (Go's
// network errors include local and remote addresses, such as the user's
// IPv6 address).
func redactLog(s string) string {
	s = reURL.ReplaceAllString(s, "(url)")
	s = reKey.ReplaceAllString(s, "(key)")
	return reAddr.ReplaceAllStringFunc(s, func(m string) string {
		if _, err := netip.ParseAddr(m); err == nil {
			return "(address)"
		}
		if _, err := netip.ParseAddrPort(m); err == nil {
			return "(address)"
		}
		return m
	})
}
