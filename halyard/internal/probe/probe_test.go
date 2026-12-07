package probe

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestEchoLatency(t *testing.T) {
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	defer pc.Close()
	go EchoServer(pc)
	l, err := UDPLatency(context.Background(), pc.LocalAddr().String(), 20, 5*time.Millisecond, 300*time.Millisecond)
	if err != nil {
		t.Fatal(err)
	}
	// Loopback round trips are far below a millisecond; Windows' monotonic
	// clock can be too coarse to see them, so 0 is a valid measurement here.
	if l.Received != 20 || l.LossPct != 0 || l.AvgMs < 0 || l.MinMs > l.AvgMs {
		t.Fatalf("%+v", l)
	}
}

func TestEchoIgnoresNonProbes(t *testing.T) {
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	defer pc.Close()
	go EchoServer(pc)
	c, _ := net.Dial("udp", pc.LocalAddr().String())
	c.Write([]byte("GET / HTTP/1.0\r\n\r\n"))
	c.SetReadDeadline(time.Now().Add(200 * time.Millisecond))
	if _, err := c.Read(make([]byte, 64)); err == nil {
		t.Fatal("echo server answered a non-probe packet")
	}
}

func TestLossMeasured(t *testing.T) {
	// Nothing listens: 100% loss must be reported, not a made-up number.
	l, err := UDPLatency(context.Background(), "127.0.0.1:1", 5, time.Millisecond, 100*time.Millisecond)
	if err == nil || l.LossPct != 100 {
		t.Fatalf("%+v %v", l, err)
	}
}

func TestSpeed(t *testing.T) {
	srv := httptest.NewServer(SpeedHandler())
	defer srv.Close()
	d, err := Download(context.Background(), http.DefaultClient, srv.URL+"/down?bytes=1000000000", time.Second)
	if err != nil || d.Mbps <= 0 {
		t.Fatalf("download %+v %v", d, err)
	}
	u, err := Upload(context.Background(), http.DefaultClient, srv.URL+"/up", 500*time.Millisecond)
	if err != nil || u.Mbps <= 0 {
		t.Fatalf("upload %+v %v", u, err)
	}
	if res, _ := http.Get(srv.URL + "/down?bytes=99999999999"); res.StatusCode != 400 {
		t.Fatal("oversized download accepted")
	}
}

// All answers together are capped, not only those to one address.
func TestEchoGlobalCap(t *testing.T) {
	old := maxEchoPerSecond
	maxEchoPerSecond = 30
	t.Cleanup(func() { maxEchoPerSecond = old })
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	defer pc.Close()
	go EchoServer(pc)
	l, _ := UDPLatency(context.Background(), pc.LocalAddr().String(), 45, time.Millisecond, 300*time.Millisecond)
	if l.Received > 30 || l.Received < 25 {
		t.Fatalf("answered %d of 45 probes sent within a second; cap is 30", l.Received)
	}
}

// The per-source limit counts a /24 (IPv4) or /64 (IPv6) as one source, so
// one host cycling through its addresses cannot use up the global budget
// and starve other clients' probes.
func TestEchoLimitPerPrefix(t *testing.T) {
	for in, want := range map[string]string{
		"192.0.2.7:1":             "192.0.2.0",
		"192.0.2.250:9":           "192.0.2.0",
		"[2001:db8:1:2:3::4]:5":   "2001:db8:1:2::",
		"[2001:db8:1:2:ffff::]:5": "2001:db8:1:2::",
	} {
		a, _ := net.ResolveUDPAddr("udp", in)
		if got := sourcePrefix(a); got != want {
			t.Errorf("sourcePrefix(%s) = %s, want %s", in, got, want)
		}
	}
	srv, _ := net.ListenPacket("udp", "127.0.0.1:0")
	defer srv.Close()
	go EchoServer(srv)
	answered := 0
	for _, src := range []string{"127.0.0.2", "127.0.0.3"} {
		c, err := net.ListenPacket("udp", src+":0")
		if err != nil {
			t.Skipf("cannot bind %s: %v", src, err)
		}
		defer c.Close()
		p := make([]byte, 16)
		binary.BigEndian.PutUint32(p, magic)
		for range 40 {
			c.WriteTo(p, srv.LocalAddr())
		}
		c.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
		for {
			if _, _, err := c.ReadFrom(p); err != nil {
				break
			}
			answered++
		}
	}
	if answered > 50 {
		t.Fatalf("two addresses in one /24 got %d answers in a second; the per-source limit is 50", answered)
	}
}

// Inside the tunnel every client is limited on its own: a neighbour in the
// same /24 of tunnel addresses flooding the echo port does not make another
// client's connection checks miss.
func TestTunnelEchoLimitPerAddress(t *testing.T) {
	srv, _ := net.ListenPacket("udp", "127.0.0.1:0")
	defer srv.Close()
	go TunnelEchoServer(srv)
	flood, err := net.ListenPacket("udp", "127.0.0.2:0")
	if err != nil {
		t.Skipf("cannot bind 127.0.0.2: %v", err)
	}
	defer flood.Close()
	p := make([]byte, 16)
	binary.BigEndian.PutUint32(p, magic)
	for range 200 { // well past the limit, within a socket buffer
		flood.WriteTo(p, srv.LocalAddr())
	}
	victim, err := net.ListenPacket("udp", "127.0.0.3:0")
	if err != nil {
		t.Skipf("cannot bind 127.0.0.3: %v", err)
	}
	defer victim.Close()
	for range 20 {
		victim.WriteTo(p, srv.LocalAddr())
	}
	got := 0
	victim.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
	for {
		if _, _, err := victim.ReadFrom(p); err != nil {
			break
		}
		got++
	}
	if got != 20 {
		t.Fatalf("victim got %d of 20 answers while a neighbour flooded", got)
	}
	// The flooder itself is still limited.
	n := 0
	flood.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
	for {
		if _, _, err := flood.ReadFrom(p); err != nil {
			break
		}
		n++
	}
	if n > 50 {
		t.Fatalf("flooding address got %d answers in a second; the limit is 50", n)
	}
}

func TestSpeedServerTimeouts(t *testing.T) {
	s := SpeedServer()
	// Long enough for a real test: the client stops downloading after 13 s
	// and gives an upload 21 s.
	if s.ReadTimeout < 25*time.Second || s.WriteTimeout < 25*time.Second || s.IdleTimeout <= 0 || s.ReadHeaderTimeout <= 0 || s.MaxHeaderBytes <= 0 || s.MaxHeaderBytes > 64<<10 {
		t.Fatalf("speed server limits: %+v", s)
	}
}

// Idle keep-alive connections, slow uploads and slow headers are closed by
// the timeouts, not held forever.
func TestSpeedServerClosesStalledConnections(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	s := SpeedServer()
	s.IdleTimeout, s.ReadTimeout, s.ReadHeaderTimeout = 200*time.Millisecond, 300*time.Millisecond, 300*time.Millisecond
	go s.Serve(LimitListener(ln, 10, 10))
	defer s.Close()
	closed := func(c net.Conn) bool {
		defer c.Close()
		c.SetReadDeadline(time.Now().Add(2 * time.Second))
		_, err := io.ReadAll(c)
		return err == nil // EOF: the server closed it (our deadline would be an error)
	}
	c, _ := net.Dial("tcp", ln.Addr().String())
	fmt.Fprintf(c, "GET /down?bytes=10 HTTP/1.1\r\nHost: x\r\n\r\n")
	if !closed(c) {
		t.Error("idle keep-alive connection not closed")
	}
	c, _ = net.Dial("tcp", ln.Addr().String())
	fmt.Fprintf(c, "POST /up HTTP/1.1\r\nHost: x\r\nContent-Length: 1000000\r\n\r\nabc")
	if !closed(c) {
		t.Error("stalled upload not closed")
	}
	c, _ = net.Dial("tcp", ln.Addr().String())
	fmt.Fprintf(c, "GET /down?bytes=10 HTTP/1.1\r\n")
	if !closed(c) {
		t.Error("slow headers not closed")
	}
}

// Connections beyond the caps are closed at once; closing one frees its
// place.
func TestLimitListener(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	l := LimitListener(ln, 3, 2)
	defer l.Close()
	accepted := make(chan net.Conn, 10)
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			accepted <- c
		}
	}()
	dial := func(src string) net.Conn {
		d := net.Dialer{LocalAddr: &net.TCPAddr{IP: net.ParseIP(src)}}
		c, err := d.Dial("tcp", ln.Addr().String())
		if err != nil {
			t.Skipf("cannot dial from %s: %v", src, err)
		}
		t.Cleanup(func() { c.Close() })
		return c
	}
	refused := func(c net.Conn) bool {
		c.SetReadDeadline(time.Now().Add(500 * time.Millisecond))
		_, err := c.Read(make([]byte, 1))
		var ne net.Error
		return err != nil && !(errors.As(err, &ne) && ne.Timeout())
	}
	dial("127.0.0.1")
	dial("127.0.0.1")
	<-accepted
	<-accepted
	if !refused(dial("127.0.0.1")) {
		t.Fatal("third connection from one address accepted (cap 2 per address)")
	}
	dial("127.0.0.2")
	s := <-accepted
	if !refused(dial("127.0.0.2")) {
		t.Fatal("fourth connection accepted (cap 3 in total)")
	}
	s.Close() // frees its place
	dial("127.0.0.2")
	select {
	case <-accepted:
	case <-time.After(time.Second):
		t.Fatal("place not freed by Close")
	}
}
