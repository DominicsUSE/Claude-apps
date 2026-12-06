package control

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"net/netip"
	"sync"
	"time"
)

// limiter is an in-memory token bucket per client. Client IPs are never
// stored as-is: the key is an HMAC with a random salt that is replaced every
// day and never written to disk, so the table cannot be turned into a record
// of who connected.
type limiter struct {
	mu      sync.Mutex
	salt    []byte
	saltAt  time.Time
	sweptAt time.Time
	buckets map[string]*bucket
}

type bucket struct {
	tokens float64
	rate   float64 // per minute
	last   time.Time
}

// maxBuckets bounds the table's memory. Sweeps run only when it is full,
// and at most once a minute, so a flood cannot make every request walk it.
var maxBuckets = 100000

// sweep drops buckets that have refilled (idle long enough to be back at
// full burst, so forgetting them changes nothing).
func (l *limiter) sweep(now time.Time) {
	if now.Sub(l.sweptAt) < time.Minute {
		return
	}
	l.sweptAt = now
	for k, b := range l.buckets {
		if now.Sub(b.last) > 10*time.Minute {
			delete(l.buckets, k)
		}
	}
}

// limitKey groups an address with the others its owner most likely
// controls: one IPv4 address, or one IPv6 /64 (a single subscriber or host
// usually gets at least a /64, so per-address keys would let one machine
// rotate through 2^64 identities).
func limitKey(ip string) string {
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return ip
	}
	a = a.Unmap()
	if a.Is4() {
		return a.String()
	}
	p, _ := a.Prefix(64)
	return p.String()
}

func (l *limiter) key(s string) string {
	m := hmac.New(sha256.New, l.salt)
	m.Write([]byte(s))
	return hex.EncodeToString(m.Sum(nil)[:12])
}

func newLimiter() *limiter { return &limiter{buckets: map[string]*bucket{}} }

func (l *limiter) allow(key string, perMin float64) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	if l.salt == nil || now.Sub(l.saltAt) > 24*time.Hour {
		l.salt = make([]byte, 32)
		rand.Read(l.salt)
		l.saltAt = now
		l.buckets = map[string]*bucket{}
	}
	k := l.key(key)
	burst := perMin * 3
	if burst < 3 {
		burst = 3
	}
	b := l.buckets[k]
	if b == nil && len(l.buckets) >= maxBuckets {
		l.sweep(now)
		if len(l.buckets) >= maxBuckets {
			// Still full of active clients: refuse newcomers instead of
			// growing without bound or evicting someone mid-burst (which
			// would hand them a fresh allowance).
			return false
		}
	}
	if b == nil {
		b = &bucket{tokens: burst, last: now}
		l.buckets[k] = b
	}
	b.tokens += now.Sub(b.last).Minutes() * perMin
	if b.tokens > burst {
		b.tokens = burst
	}
	b.last, b.rate = now, perMin
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

// peek reports whether key has a token left without spending it. With
// allow(key, perMin) called only on failures, the pair makes a lockout: a
// key that keeps failing runs out, a key that succeeds costs nothing.
func (l *limiter) peek(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.salt == nil {
		return true
	}
	b := l.buckets[l.key(key)]
	if b == nil {
		return true
	}
	return b.tokens+time.Since(b.last).Minutes()*b.rate >= 1
}
