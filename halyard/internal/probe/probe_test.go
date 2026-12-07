package probe

import (
	"context"
	"encoding/binary"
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
