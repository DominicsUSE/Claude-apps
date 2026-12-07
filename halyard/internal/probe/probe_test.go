package probe

import (
	"context"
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
