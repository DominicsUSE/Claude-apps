package daemon

import (
	"net/netip"
	"regexp"
	"strings"
)

var (
	// URLs: a *url.Error quotes the whole request URL, which for device
	// calls carries the device's public key.
	reURL = regexp.MustCompile(`[A-Za-z][A-Za-z0-9+.-]*://[^\s"]+`)
	// WireGuard keys: 32 bytes in standard base64 (44 characters ending in
	// '='), also percent-encoded as they appear in a request path.
	reKey = regexp.MustCompile(`(?:[A-Za-z0-9+/]|%2[BbFf]){43}(?:=|%3[Dd])`)
	// Keys in other spellings: base64 without padding, base64url, hex.
	// Long runs mixing upper case, lower case and digits (so plain words and
	// file paths stay).
	reToken = regexp.MustCompile(`[A-Za-z0-9+/_-]{43,}=*`)
	// Address candidates; each is checked with netip so times ("15:04:05")
	// and version numbers stay. An IPv6 address may end in "::".
	reAddr = regexp.MustCompile(`[0-9A-Fa-f]*[.:][0-9A-Fa-f.:]*(?:[0-9A-Fa-f]|::)(?:%[0-9A-Za-z.]+)?`)
)

func isAddr(m string) bool {
	if _, err := netip.ParseAddr(m); err == nil {
		return true
	}
	_, err := netip.ParseAddrPort(m)
	return err == nil
}

func mixed(s string) bool {
	var up, low, dig bool
	for _, c := range s {
		switch {
		case c >= 'A' && c <= 'Z':
			up = true
		case c >= 'a' && c <= 'z':
			low = true
		case c >= '0' && c <= '9':
			dig = true
		}
	}
	return dig && (up && low || !up && !low || isHex(s))
}

func isHex(s string) bool {
	return len(strings.Trim(s, "0123456789abcdefABCDEF")) == 0
}

// redactLog removes what would identify the device or the user's networks
// from a diagnostic log line: URLs, WireGuard keys and IP addresses (Go's
// network errors include local and remote addresses, such as the user's
// IPv6 address).
func redactLog(s string) string {
	s = reURL.ReplaceAllString(s, "(url)")
	s = reKey.ReplaceAllString(s, "(key)")
	s = reToken.ReplaceAllStringFunc(s, func(m string) string {
		if mixed(m) {
			return "(key)"
		}
		return m
	})
	var out strings.Builder
	last := 0
	for _, ix := range reAddr.FindAllStringIndex(s, -1) {
		i, j := ix[0], ix[1]
		m := s[i:j]
		// "server:203.0.113.7", "via:2001:db8::1": a match that starts
		// inside a word (here "a:2001:db8::1", itself a valid address)
		// is taken from the colon after the word.
		if i > 0 && isLetter(s[i-1]) {
			k := strings.IndexByte(m, ':')
			if k < 0 {
				continue
			}
			i, m = i+k+1, m[k+1:]
		}
		if isAddr(m) {
			out.WriteString(s[last:i])
			out.WriteString("(address)")
			last = j
		}
	}
	out.WriteString(s[last:])
	return out.String()
}

func isLetter(c byte) bool { return c >= 'A' && c <= 'Z' || c >= 'a' && c <= 'z' }
