// webhost plays "the internet" in the end-to-end test: an HTTP server that
// reports the address a request came from, and a DNS server that answers
// every name and records who asked (so the test can prove DNS queries leave
// from the VPN server, not from the client).
package main

import (
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"

	"github.com/miekg/dns"
)

func main() {
	addrs := flag.String("http", "", "comma-separated HTTP listen addresses")
	dnsAddr := flag.String("dns", "", "DNS listen address")
	dnsLog := flag.String("dnslog", "", "file to append 'name source' lines to")
	flag.Parse()
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host, _, _ := net.SplitHostPort(r.RemoteAddr)
		fmt.Fprint(w, host)
	})
	for _, a := range strings.Split(*addrs, ",") {
		go func(a string) { log.Fatal(http.ListenAndServe(a, h)) }(a)
	}
	var mu sync.Mutex
	f, _ := os.OpenFile(*dnsLog, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	dh := dns.HandlerFunc(func(w dns.ResponseWriter, q *dns.Msg) {
		m := new(dns.Msg)
		m.SetReply(q)
		qq := q.Question[0]
		host, _, _ := net.SplitHostPort(w.RemoteAddr().String())
		mu.Lock()
		fmt.Fprintf(f, "%s %s\n", qq.Name, host)
		mu.Unlock()
		switch qq.Qtype {
		case dns.TypeA:
			rr, _ := dns.NewRR(qq.Name + " 1 IN A 172.30.4.2")
			m.Answer = append(m.Answer, rr)
		case dns.TypeAAAA:
			rr, _ := dns.NewRR(qq.Name + " 1 IN AAAA 2001:db8:4::2")
			m.Answer = append(m.Answer, rr)
		}
		w.WriteMsg(m)
	})
	go func() { log.Fatal((&dns.Server{Addr: *dnsAddr, Net: "tcp", Handler: dh}).ListenAndServe()) }()
	log.Fatal((&dns.Server{Addr: *dnsAddr, Net: "udp", Handler: dh}).ListenAndServe())
}
