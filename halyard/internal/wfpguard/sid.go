package wfpguard

import (
	"crypto/sha1" // #nosec G505 -- Windows derives service SIDs with SHA-1; not used for security here
	"encoding/binary"
	"fmt"
	"strings"
	"unicode/utf16"
)

// ServiceSID is the SID Windows gives a service (NT SERVICE\name):
// S-1-5-80 followed by the SHA-1 of the upper-case UTF-16LE name as five
// little-endian 32-bit numbers. Computed, so it works before the service
// exists and does not depend on a lookup.
func ServiceSID(name string) string {
	u := utf16.Encode([]rune(strings.ToUpper(name)))
	b := make([]byte, 2*len(u))
	for i, c := range u {
		binary.LittleEndian.PutUint16(b[2*i:], c)
	}
	sum := sha1.Sum(b) // #nosec G401 -- the algorithm Windows uses for service SIDs
	parts := []string{"S-1-5-80"}
	for i := 0; i < 5; i++ {
		parts = append(parts, fmt.Sprint(binary.LittleEndian.Uint32(sum[4*i:])))
	}
	return strings.Join(parts, "-")
}
