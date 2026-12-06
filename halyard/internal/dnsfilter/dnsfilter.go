// Package dnsfilter is the resolver every VPN node runs on its tunnel side.
// It forwards to a local recursive resolver (Unbound on production nodes), so
// queries never go to a third-party DNS company, and optionally blocks
// tracker/ad or malware domains. It keeps no query log: nothing about a query
// outlives the request, and only aggregate counters exist.
package dnsfilter

import (
	"bufio"
	"io"
	"net"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/miekg/dns"
)

type Level int

const (
	NoFilter Level = iota
	Trackers       // ads + trackers
	Malware        // ads + trackers + malware
)

type Filter struct {
	mu       sync.RWMutex
	trackers map[string]struct{}
	malware  map[string]struct{}
	Upstream string
	Blocked  atomic.Uint64
	Answered atomic.Uint64
	client   *dns.Client
}

func New(upstream string) *Filter {
	return &Filter{Upstream: upstream, trackers: map[string]struct{}{}, malware: map[string]struct{}{},
		client: &dns.Client{Timeout: 4 * time.Second}}
}

// LoadList reads hosts-format ("0.0.0.0 domain") or plain domain lists.
func (f *Filter) LoadList(level Level, r io.Reader) (int, error) {
	m := map[string]struct{}{}
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		line := sc.Text()
		if i := strings.IndexAny(line, "#!"); i >= 0 {
			line = line[:i]
		}
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		d := fields[len(fields)-1]
		d = strings.ToLower(strings.TrimSuffix(d, "."))
		if d == "localhost" || !strings.Contains(d, ".") {
			continue
		}
		m[d] = struct{}{}
	}
	f.mu.Lock()
	if level == Malware {
		f.malware = m
	} else {
		f.trackers = m
	}
	f.mu.Unlock()
	return len(m), sc.Err()
}

func (f *Filter) blocked(level Level, name string) bool {
	if level == NoFilter {
		return false
	}
	name = strings.ToLower(strings.TrimSuffix(name, "."))
	f.mu.RLock()
	defer f.mu.RUnlock()
	for {
		if _, ok := f.trackers[name]; ok {
			return true
		}
		if level == Malware {
			if _, ok := f.malware[name]; ok {
				return true
			}
		}
		i := strings.IndexByte(name, '.')
		if i < 0 {
			return false
		}
		name = name[i+1:]
	}
}

// Handler returns a dns.Handler for one filtering level. Blocked names get a
// NXDOMAIN answer (never a redirect to an ad or "block page" server).
func (f *Filter) Handler(level Level) dns.Handler {
	return dns.HandlerFunc(func(w dns.ResponseWriter, q *dns.Msg) {
		if len(q.Question) != 1 {
			m := new(dns.Msg)
			m.SetRcode(q, dns.RcodeFormatError)
			w.WriteMsg(m)
			return
		}
		if f.blocked(level, q.Question[0].Name) {
			f.Blocked.Add(1)
			m := new(dns.Msg)
			m.SetRcode(q, dns.RcodeNameError)
			m.RecursionAvailable = true
			w.WriteMsg(m)
			return
		}
		net := "udp"
		if _, ok := w.RemoteAddr().(*netTCPAddr); ok {
			net = "tcp"
		}
		c := *f.client
		c.Net = net
		r, _, err := c.Exchange(q, f.Upstream)
		if err != nil {
			m := new(dns.Msg)
			m.SetRcode(q, dns.RcodeServerFailure)
			w.WriteMsg(m)
			return
		}
		f.Answered.Add(1)
		w.WriteMsg(r)
	})
}

type netTCPAddr = net.TCPAddr

// Serve listens on addr (UDP and TCP) for one filtering level.
func (f *Filter) Serve(addr string, level Level) (stop func(), err error) {
	h := f.Handler(level)
	u := &dns.Server{Addr: addr, Net: "udp", Handler: h}
	t := &dns.Server{Addr: addr, Net: "tcp", Handler: h}
	errc := make(chan error, 2)
	started := make(chan struct{}, 2)
	u.NotifyStartedFunc = func() { started <- struct{}{} }
	t.NotifyStartedFunc = func() { started <- struct{}{} }
	go func() { errc <- u.ListenAndServe() }()
	go func() { errc <- t.ListenAndServe() }()
	for i := 0; i < 2; i++ {
		select {
		case <-started:
		case err := <-errc:
			u.Shutdown()
			t.Shutdown()
			return nil, err
		}
	}
	return func() { u.Shutdown(); t.Shutdown() }, nil
}
