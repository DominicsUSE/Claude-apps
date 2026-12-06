package dnsfilter

import (
	"net"
	"strings"
	"testing"

	"github.com/miekg/dns"
)

func TestFilterLevels(t *testing.T) {
	// Fake upstream that answers everything with 192.0.2.1.
	up := &dns.Server{Addr: "127.0.0.1:0", Net: "udp", Handler: dns.HandlerFunc(func(w dns.ResponseWriter, q *dns.Msg) {
		m := new(dns.Msg)
		m.SetReply(q)
		rr, _ := dns.NewRR(q.Question[0].Name + " 60 IN A 192.0.2.1")
		m.Answer = []dns.RR{rr}
		w.WriteMsg(m)
	})}
	pc, _ := net.ListenPacket("udp", "127.0.0.1:0")
	up.PacketConn = pc
	go up.ActivateAndServe()
	defer up.Shutdown()

	f := New(pc.LocalAddr().String())
	f.LoadList(Trackers, strings.NewReader("0.0.0.0 tracker.example\n# comment\nads.example.net\n"))
	f.LoadList(Malware, strings.NewReader("evil.example\n"))

	cases := []struct {
		level Level
		name  string
		block bool
	}{
		{NoFilter, "tracker.example.", false},
		{Trackers, "tracker.example.", true},
		{Trackers, "sub.tracker.example.", true},
		{Trackers, "evil.example.", false},
		{Malware, "evil.example.", true},
		{Malware, "ads.example.net.", true},
		{Malware, "example.com.", false},
	}
	for _, c := range cases {
		if got := f.blocked(c.level, c.name); got != c.block {
			t.Errorf("level %d %s: blocked=%v want %v", c.level, c.name, got, c.block)
		}
	}

	// End to end through a real listener.
	l, _ := net.ListenPacket("udp", "127.0.0.1:0")
	srv := &dns.Server{PacketConn: l, Handler: f.Handler(Trackers)}
	go srv.ActivateAndServe()
	defer srv.Shutdown()
	c := new(dns.Client)
	m := new(dns.Msg)
	m.SetQuestion("tracker.example.", dns.TypeA)
	r, _, err := c.Exchange(m, l.LocalAddr().String())
	if err != nil || r.Rcode != dns.RcodeNameError {
		t.Fatalf("blocked name: %v %v", r, err)
	}
	m.SetQuestion("example.com.", dns.TypeA)
	r, _, err = c.Exchange(m, l.LocalAddr().String())
	if err != nil || len(r.Answer) != 1 {
		t.Fatalf("forwarded name: %v %v", r, err)
	}
}
