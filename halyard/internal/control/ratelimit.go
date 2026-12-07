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

// limiter is an in-memory token bucket per client.
//
// What it retains, and for how long: for each client (one IPv4 address or
// one IPv6 /64, plus the route) a bucket holding a token count and the time
// of the client's last request, keyed by HMAC(salt, client and route). The
// address itself is never stored, and nothing is written to disk. The salt
// is random, kept only in memory, and replaced every hour; the whole table
// is dropped with it. A bucket is also dropped once it has been idle for ten
// minutes or for as long as it takes to refill, whichever is longer. So the
// table describes at most the last hour, and mostly the last ten minutes.
// While a salt is live, anyone who can read this process's memory could
// still test every IPv4 address (2^32 HMACs) against the table and learn
// which ones made a request in that window; that is the residual exposure.
type limiter struct {
	mu      sync.Mutex
	now     func() time.Time
	salt    []byte
	saltAt  time.Time
	sweptAt time.Time
	buckets map[string]*bucket
}

type bucket struct {
	tokens float64
	rate   float64 // per minute
	burst  float64
	last   time.Time
}

// maxBuckets bounds the table's memory.
var maxBuckets = 100000

const (
	saltLifetime = time.Hour
	minIdle      = 10 * time.Minute
)

// forgetAfter is how long a bucket must be idle before dropping it changes
// nothing: it is back at full burst by then.
func (b *bucket) forgetAfter() time.Duration {
	return max(minIdle, time.Duration(b.burst/b.rate*float64(time.Minute)))
}

// sweep drops buckets that have refilled. It walks the table at most once a
// minute, so a flood cannot make every request walk it.
func (l *limiter) sweep(now time.Time) {
	if now.Sub(l.sweptAt) < time.Minute {
		return
	}
	l.sweptAt = now
	for k, b := range l.buckets {
		if now.Sub(b.last) > b.forgetAfter() {
			delete(l.buckets, k)
		}
	}
}

// evictOne makes room in a full table: of a few buckets picked at random
// (map order), it drops the one idle longest. A newcomer always gets in, so
// a flood of addresses cannot lock every new client out; the price is that
// an evicted client may get a fresh allowance early.
func (l *limiter) evictOne() {
	var victim string
	var oldest time.Time
	n := 0
	for k, b := range l.buckets {
		if n == 0 || b.last.Before(oldest) {
			victim, oldest = k, b.last
		}
		if n++; n == 8 {
			break
		}
	}
	delete(l.buckets, victim)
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

func newLimiter() *limiter { return &limiter{now: time.Now, buckets: map[string]*bucket{}} }

// allow spends one token of key's bucket: perMin tokens a minute, with a
// burst of three minutes' worth (at least 3).
func (l *limiter) allow(key string, perMin float64) bool {
	return l.take(key, perMin, max(3, perMin*3))
}

// take is allow with an explicit burst.
func (l *limiter) take(key string, perMin, burst float64) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	if l.salt == nil || now.Sub(l.saltAt) >= saltLifetime {
		// Buckets keyed with the old salt go with it.
		l.salt = make([]byte, 32)
		rand.Read(l.salt)
		l.saltAt, l.sweptAt = now, now
		l.buckets = map[string]*bucket{}
	}
	l.sweep(now)
	k := l.key(key)
	b := l.buckets[k]
	if b == nil {
		if len(l.buckets) >= maxBuckets {
			l.evictOne()
		}
		b = &bucket{tokens: burst, last: now}
		l.buckets[k] = b
	}
	b.tokens = min(b.tokens+now.Sub(b.last).Minutes()*perMin, burst)
	b.last, b.rate, b.burst = now, perMin, burst
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}

// refund gives back a token spent by allow or take, for an attempt that
// turned out to be legitimate.
func (l *limiter) refund(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.salt == nil {
		return
	}
	if b := l.buckets[l.key(key)]; b != nil {
		b.tokens = min(b.tokens+1, b.burst)
	}
}

// peek reports whether key has a token left without spending it.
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
	return b.tokens+l.now().Sub(b.last).Minutes()*b.rate >= 1
}
