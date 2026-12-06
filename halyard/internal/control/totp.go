package control

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/subtle"
	"encoding/base32"
	"encoding/binary"
	"fmt"
	"strings"
	"sync"
	"time"
)

// RFC 6238 TOTP (SHA-1, 6 digits, 30 s), compatible with standard
// authenticator apps. One step of clock skew is accepted either way.

func newTOTPSecret() string {
	b := make([]byte, 20)
	rand.Read(b)
	return base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(b)
}

func totpAt(secret string, counter uint64) (string, error) {
	key, err := base32.StdEncoding.WithPadding(base32.NoPadding).DecodeString(strings.ToUpper(secret))
	if err != nil {
		return "", err
	}
	var msg [8]byte
	binary.BigEndian.PutUint64(msg[:], counter)
	m := hmac.New(sha1.New, key)
	m.Write(msg[:])
	sum := m.Sum(nil)
	off := sum[len(sum)-1] & 0x0f
	code := binary.BigEndian.Uint32(sum[off:off+4]) & 0x7fffffff
	return fmt.Sprintf("%06d", code%1_000_000), nil
}

var (
	usedMu    sync.Mutex
	usedCodes = map[string]time.Time{} // replay protection for the validity window
)

func verifyTOTP(secret, code string, now time.Time) bool {
	if len(code) != 6 {
		return false
	}
	c := uint64(now.Unix() / 30) // #nosec G115 -- RFC 6238 time step: positive for any real clock
	for _, d := range []int64{-1, 0, 1} {
		want, err := totpAt(secret, uint64(int64(c)+d)) // #nosec G115 -- RFC 6238 time step: positive for any real clock
		if err == nil && subtle.ConstantTimeCompare([]byte(want), []byte(code)) == 1 {
			usedMu.Lock()
			defer usedMu.Unlock()
			for k, t := range usedCodes {
				if now.Sub(t) > 2*time.Minute {
					delete(usedCodes, k)
				}
			}
			k := secret + code
			if _, used := usedCodes[k]; used {
				return false
			}
			usedCodes[k] = now
			return true
		}
	}
	return false
}

// TOTPCode is exported for the admin CLI and tests.
func TOTPCode(secret string, now time.Time) string {
	c, _ := totpAt(secret, uint64(now.Unix()/30)) // #nosec G115 -- RFC 6238 time step: positive for any real clock
	return c
}
