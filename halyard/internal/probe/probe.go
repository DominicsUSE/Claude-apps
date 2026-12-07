// Package probe measures real network quality. Nothing here estimates or
// invents a number: every value comes from packets or bytes actually timed.
//
// Server side (on VPN nodes):
//   - EchoServer: a UDP echo used for latency, jitter and loss. On the public
//     address it lets the client rank servers before connecting (WireGuard
//     itself does not answer unauthenticated packets). It replies only to
//     the 16-byte probe format and is rate-limited per source.
//   - SpeedHandler: HTTP download/upload endpoints on the tunnel address, so
//     a speed test through the VPN involves no third party.
package probe

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net"
	"net/http"
	"sort"
	"strconv"
	"sync"
	"time"
)

const magic = 0x48594c44 // "HYLD"

// ---- server ----

// maxEchoPerSecond bounds all answers together: enough for a few hundred
// clients measuring latency at once (a measurement is a handful of probes).
var maxEchoPerSecond = 2000

// EchoServer answers probes on a public address: limited per source /24
// (IPv4) or /64 (IPv6) and in total, as sources there can be spoofed.
func EchoServer(conn net.PacketConn) { echoServe(conn, sourcePrefix, maxEchoPerSecond) }

// TunnelEchoServer answers probes inside the tunnel, where WireGuard
// authenticates each source address: limited per single address, so clients
// that share a /24 of tunnel addresses cannot use up each other's budget
// (the daemon's connection check reconnects after a few missed probes).
// There is no global cap: answers can only go to authenticated peers, and
// one would let a few clients together starve every other one.
func TunnelEchoServer(conn net.PacketConn) { echoServe(conn, sourceAddr, 0) }

func sourceAddr(a net.Addr) string {
	if u, ok := a.(*net.UDPAddr); ok {
		return u.IP.String()
	}
	host, _, _ := net.SplitHostPort(a.String())
	return host
}

func echoServe(conn net.PacketConn, source func(net.Addr) string, maxTotal int) {
	type rate struct {
		n     int
		reset time.Time
	}
	limits := map[string]*rate{}
	// A global cap as well: the per-address limit alone lets someone who
	// spoofs many source addresses bounce 16-byte answers at as many
	// victims (and a full table resets every address's count).
	var total rate
	buf := make([]byte, 64)
	for {
		n, addr, err := conn.ReadFrom(buf)
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		if n != 16 || binary.BigEndian.Uint32(buf) != magic {
			continue // not a probe: silently ignore (no amplification, no fingerprinting help)
		}
		host := source(addr)
		now := time.Now()
		r := limits[host]
		if r == nil || now.After(r.reset) {
			if len(limits) > 50000 {
				limits = map[string]*rate{}
			}
			r = &rate{reset: now.Add(time.Second)}
			limits[host] = r
		}
		if r.n++; r.n > 50 {
			continue
		}
		if now.After(total.reset) {
			total = rate{reset: now.Add(time.Second)}
		}
		if total.n++; maxTotal > 0 && total.n > maxTotal {
			continue
		}
		conn.WriteTo(buf[:16], addr)
	}
}

// sourcePrefix is what the per-source limit counts by: the /24 of an IPv4
// address and the /64 of an IPv6 one. One host usually holds a whole IPv6
// /64, so counting single addresses would let it use up the global budget
// on its own (40 addresses at 50 a second) and starve every real client's
// latency probes.
func sourcePrefix(a net.Addr) string {
	u, ok := a.(*net.UDPAddr)
	if !ok {
		host, _, _ := net.SplitHostPort(a.String())
		return host
	}
	if v4 := u.IP.To4(); v4 != nil {
		return v4.Mask(net.CIDRMask(24, 32)).String()
	}
	return u.IP.Mask(net.CIDRMask(64, 128)).String()
}

const maxDownload = 1 << 30

// Speed-test server limits. The process also serves every client's DNS, so a
// client must not be able to tie up its memory with connections that never
// finish. A real test (Download for 8 s, cancelled by the client after 13 s;
// Upload for 6 s, given 21 s) fits well inside the timeouts, and it uses one
// connection at a time.
const (
	speedReadTimeout   = 30 * time.Second // whole request, upload body included
	speedWriteTimeout  = 30 * time.Second // from the end of the headers to the end of the answer
	speedIdleTimeout   = 15 * time.Second
	speedMaxConns      = 64
	speedMaxConnsPerIP = 4
)

// SpeedServer is the HTTP server for SpeedHandler, with the timeouts above.
func SpeedServer() *http.Server {
	return &http.Server{
		Handler:           SpeedHandler(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       speedReadTimeout,
		WriteTimeout:      speedWriteTimeout,
		IdleTimeout:       speedIdleTimeout,
		MaxHeaderBytes:    8 << 10,
		// No error log: Go's default would write client tunnel addresses to
		// the journal on connection errors.
		ErrorLog: log.New(io.Discard, "", 0),
	}
}

// ServeSpeed serves the speed test on ln with a cap on connections, in total
// and per source address.
func ServeSpeed(ln net.Listener) error {
	return SpeedServer().Serve(LimitListener(ln, speedMaxConns, speedMaxConnsPerIP))
}

// LimitListener closes accepted connections beyond total open ones, or
// beyond perIP open ones from the same address, at once.
func LimitListener(ln net.Listener, total, perIP int) net.Listener {
	return &limitListener{Listener: ln, total: total, perIP: perIP, open: map[string]int{}}
}

type limitListener struct {
	net.Listener
	total, perIP int
	mu           sync.Mutex
	n            int
	open         map[string]int
}

func (l *limitListener) Accept() (net.Conn, error) {
	for {
		c, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		host, _, _ := net.SplitHostPort(c.RemoteAddr().String())
		l.mu.Lock()
		if l.n >= l.total || l.open[host] >= l.perIP {
			l.mu.Unlock()
			c.Close()
			continue
		}
		l.n++
		l.open[host]++
		l.mu.Unlock()
		return &limitConn{Conn: c, release: func() {
			l.mu.Lock()
			l.n--
			if l.open[host]--; l.open[host] <= 0 {
				delete(l.open, host)
			}
			l.mu.Unlock()
		}}, nil
	}
}

type limitConn struct {
	net.Conn
	once    sync.Once
	release func()
}

func (c *limitConn) Close() error {
	err := c.Conn.Close()
	c.once.Do(c.release)
	return err
}

func SpeedHandler() http.Handler {
	mux := http.NewServeMux()
	zeros := make([]byte, 64<<10)
	rand.Read(zeros) // incompressible
	mux.HandleFunc("GET /down", func(w http.ResponseWriter, r *http.Request) {
		n, err := strconv.ParseInt(r.URL.Query().Get("bytes"), 10, 64)
		if err != nil || n <= 0 || n > maxDownload {
			http.Error(w, "bytes must be 1.."+strconv.Itoa(maxDownload), 400)
			return
		}
		w.Header().Set("Content-Length", strconv.FormatInt(n, 10))
		w.Header().Set("Content-Type", "application/octet-stream")
		for n > 0 {
			c := int64(len(zeros))
			if n < c {
				c = n
			}
			if _, err := w.Write(zeros[:c]); err != nil {
				return
			}
			n -= c
		}
	})
	mux.HandleFunc("POST /up", func(w http.ResponseWriter, r *http.Request) {
		n, _ := io.Copy(io.Discard, io.LimitReader(r.Body, maxDownload))
		fmt.Fprintf(w, "%d", n)
	})
	return mux
}

// ---- client ----

type Latency struct {
	Sent     int     `json:"sent"`
	Received int     `json:"received"`
	LossPct  float64 `json:"lossPct"`
	MinMs    float64 `json:"minMs"`
	AvgMs    float64 `json:"avgMs"`
	MedianMs float64 `json:"medianMs"`
	JitterMs float64 `json:"jitterMs"` // mean absolute difference between consecutive RTTs (RFC 3550 style)
}

// UDPLatency sends count probes spaced by interval and waits up to timeout
// for stragglers. Probes carry a sequence number so reordered or duplicate
// replies are matched correctly.
func UDPLatency(ctx context.Context, addr string, count int, interval, timeout time.Duration) (Latency, error) {
	res := Latency{Sent: count}
	c, err := net.Dial("udp", addr)
	if err != nil {
		return res, err
	}
	defer c.Close()
	sent := make([]time.Time, count)
	rtts := make([]float64, count)
	for i := range rtts {
		rtts[i] = -1
	}
	var mu sync.Mutex
	done := make(chan struct{})
	go func() {
		defer close(done)
		buf := make([]byte, 64)
		for {
			c.SetReadDeadline(time.Now().Add(timeout))
			n, err := c.Read(buf)
			if err != nil {
				return
			}
			if n != 16 || binary.BigEndian.Uint32(buf) != magic {
				continue
			}
			seq := int(binary.BigEndian.Uint32(buf[4:]))
			mu.Lock()
			if seq >= 0 && seq < count && rtts[seq] < 0 && !sent[seq].IsZero() {
				rtts[seq] = float64(time.Since(sent[seq]).Microseconds()) / 1000
			}
			mu.Unlock()
		}
	}()
	pkt := make([]byte, 16)
	binary.BigEndian.PutUint32(pkt, magic)
	rand.Read(pkt[8:])
	for i := 0; i < count; i++ {
		if ctx.Err() != nil {
			break
		}
		binary.BigEndian.PutUint32(pkt[4:], uint32(i))
		mu.Lock()
		sent[i] = time.Now()
		mu.Unlock()
		c.Write(pkt)
		time.Sleep(interval)
	}
	<-done
	var got []float64
	var jit float64
	prev := -1.0
	for _, r := range rtts {
		if r < 0 {
			continue
		}
		got = append(got, r)
		if prev >= 0 {
			jit += math.Abs(r - prev)
		}
		prev = r
	}
	res.Received = len(got)
	res.LossPct = 100 * float64(count-len(got)) / float64(count)
	if len(got) == 0 {
		return res, errors.New("no replies")
	}
	if len(got) > 1 {
		res.JitterMs = round(jit / float64(len(got)-1))
	}
	sort.Float64s(got)
	sum := 0.0
	for _, r := range got {
		sum += r
	}
	res.MinMs, res.AvgMs, res.MedianMs = round(got[0]), round(sum/float64(len(got))), round(got[len(got)/2])
	return res, nil
}

func round(f float64) float64 { return math.Round(f*100) / 100 }

type Throughput struct {
	Bytes   int64   `json:"bytes"`
	Seconds float64 `json:"seconds"`
	Mbps    float64 `json:"mbps"`
}

// Download streams from url for at most dur and measures goodput after a
// short warm-up so TCP slow start does not understate the result.
func Download(ctx context.Context, client *http.Client, url string, dur time.Duration) (Throughput, error) {
	ctx, cancel := context.WithTimeout(ctx, dur+5*time.Second)
	defer cancel()
	req, _ := http.NewRequestWithContext(ctx, "GET", url, nil)
	res, err := client.Do(req)
	if err != nil {
		return Throughput{}, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return Throughput{}, fmt.Errorf("download: HTTP %d", res.StatusCode)
	}
	buf := make([]byte, 256<<10)
	start := time.Now()
	warm := 500 * time.Millisecond
	var measured, total int64
	var mStart time.Time
	for time.Since(start) < dur+warm {
		n, err := res.Body.Read(buf)
		total += int64(n)
		if time.Since(start) >= warm {
			if mStart.IsZero() {
				mStart = time.Now()
			} else {
				measured += int64(n)
			}
		}
		if err != nil {
			break
		}
	}
	if mStart.IsZero() || measured == 0 {
		// The whole transfer finished inside the warm-up (very fast link):
		// report the full transfer rather than nothing.
		secs := time.Since(start).Seconds()
		return Throughput{total, round(secs), round(float64(total) * 8 / secs / 1e6)}, nil
	}
	secs := time.Since(mStart).Seconds()
	return Throughput{measured, round(secs), round(float64(measured) * 8 / secs / 1e6)}, nil
}

type countingReader struct {
	n        int64
	deadline time.Time
	buf      []byte
}

func (c *countingReader) Read(p []byte) (int, error) {
	if time.Now().After(c.deadline) {
		return 0, io.EOF
	}
	n := copy(p, c.buf)
	c.n += int64(n)
	return n, nil
}

// Upload posts data for dur and times it end to end (until the server
// confirms receipt), which is the honest number for upload.
func Upload(ctx context.Context, client *http.Client, url string, dur time.Duration) (Throughput, error) {
	buf := make([]byte, 64<<10)
	rand.Read(buf)
	cr := &countingReader{deadline: time.Now().Add(dur), buf: buf}
	ctx, cancel := context.WithTimeout(ctx, dur+15*time.Second)
	defer cancel()
	req, _ := http.NewRequestWithContext(ctx, "POST", url, cr)
	req.Header.Set("Content-Type", "application/octet-stream")
	start := time.Now()
	res, err := client.Do(req)
	if err != nil {
		return Throughput{}, err
	}
	io.Copy(io.Discard, res.Body)
	res.Body.Close()
	secs := time.Since(start).Seconds()
	return Throughput{cr.n, round(secs), round(float64(cr.n) * 8 / secs / 1e6)}, nil
}
