package control

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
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
	buckets map[string]*bucket
}

type bucket struct {
	tokens float64
	last   time.Time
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
	m := hmac.New(sha256.New, l.salt)
	m.Write([]byte(key))
	k := hex.EncodeToString(m.Sum(nil)[:12])
	burst := perMin * 3
	if burst < 3 {
		burst = 3
	}
	b := l.buckets[k]
	if b == nil {
		b = &bucket{tokens: burst, last: now}
		l.buckets[k] = b
	}
	b.tokens += now.Sub(b.last).Minutes() * perMin
	if b.tokens > burst {
		b.tokens = burst
	}
	b.last = now
	if len(l.buckets) > 100000 { // memory bound under attack
		for kk, bb := range l.buckets {
			if now.Sub(bb.last) > 10*time.Minute {
				delete(l.buckets, kk)
			}
		}
	}
	if b.tokens < 1 {
		return false
	}
	b.tokens--
	return true
}
