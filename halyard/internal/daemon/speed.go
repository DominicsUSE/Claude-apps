package daemon

import (
	"context"
	"errors"
	"net"
	"net/http"
	"sort"
	"time"

	"github.com/DominicsUSE/Claude-apps/halyard/internal/probe"
	"github.com/DominicsUSE/Claude-apps/halyard/internal/serverlist"
)

// SpeedResult is one measured run. Every number is measured; nothing is
// estimated or filled in. Fields are zero when that part could not run, and
// Errors says why.
type SpeedResult struct {
	Target    string           `json:"target"`
	Connected bool             `json:"connected"`
	Server    string           `json:"server,omitempty"`
	At        time.Time        `json:"at"`
	Latency   probe.Latency    `json:"latency"`
	Download  probe.Throughput `json:"download"`
	Upload    probe.Throughput `json:"upload"`
	Errors    []string         `json:"errors,omitempty"`
}

// Speed targets:
//
//	"vpn":        the connected VPN server itself, over the tunnel. No third
//	              party involved. Measures the tunnel, not the open internet.
//	"cloudflare": speed.cloudflare.com (a third party, listed in the app's
//	              external services). Works connected or not, so the user can
//	              compare before and after connecting.
func (d *Daemon) SpeedTest(ctx context.Context, target string) (*SpeedResult, error) {
	st := d.Status()
	r := &SpeedResult{Target: target, Connected: st.State == StateConnected, At: time.Now()}
	if st.Server != nil {
		r.Server = st.Server.ID
	}
	hc := &http.Client{Transport: &http.Transport{Proxy: nil, DisableCompression: true}}
	var down, up string
	switch target {
	case "vpn":
		if !r.Connected || st.Profile != "managed" {
			return nil, errors.New("connect to a Halyard server first; the VPN speed test runs against that server")
		}
		l, err := probe.UDPLatency(ctx, net.JoinHostPort(serverlist.GatewayV4, "7"), 40, 50*time.Millisecond, time.Second)
		r.Latency = l
		if err != nil {
			r.Errors = append(r.Errors, "latency: "+err.Error())
		}
		base := "http://" + serverlist.GatewayV4 + ":8080"
		down, up = base+"/down?bytes=1073741824", base+"/up"
	case "cloudflare":
		r.Latency = tcpLatency(ctx, "speed.cloudflare.com:443", 20)
		down, up = "https://speed.cloudflare.com/__down?bytes=500000000", "https://speed.cloudflare.com/__up"
	default:
		return nil, errors.New("unknown speed test target")
	}
	if dl, err := probe.Download(ctx, hc, down, 8*time.Second); err != nil {
		r.Errors = append(r.Errors, "download: "+err.Error())
	} else {
		r.Download = dl
	}
	if ul, err := probe.Upload(ctx, hc, up, 6*time.Second); err != nil {
		r.Errors = append(r.Errors, "upload: "+err.Error())
	} else {
		r.Upload = ul
	}
	key := target + map[bool]string{true: ":connected", false: ":direct"}[r.Connected]
	d.mu.Lock()
	d.speed[key] = r
	d.mu.Unlock()
	return r, nil
}

func (d *Daemon) SpeedResults() map[string]*SpeedResult {
	d.mu.Lock()
	defer d.mu.Unlock()
	out := map[string]*SpeedResult{}
	for k, v := range d.speed {
		out[k] = v
	}
	return out
}

// tcpLatency times TCP handshakes, which needs no special privileges and
// works through any firewall that allows HTTPS. A failed connect counts as loss.
func tcpLatency(ctx context.Context, addr string, n int) probe.Latency {
	l := probe.Latency{Sent: n}
	var rtts []float64
	dialer := net.Dialer{Timeout: 2 * time.Second}
	for i := 0; i < n && ctx.Err() == nil; i++ {
		start := time.Now()
		c, err := dialer.DialContext(ctx, "tcp", addr)
		if err == nil {
			rtts = append(rtts, float64(time.Since(start).Microseconds())/1000)
			c.Close()
		}
		time.Sleep(50 * time.Millisecond)
	}
	l.Received = len(rtts)
	l.LossPct = 100 * float64(n-len(rtts)) / float64(n)
	if len(rtts) == 0 {
		return l
	}
	var jit, sum float64
	for i, r := range rtts {
		sum += r
		if i > 0 {
			jit += abs(r - rtts[i-1])
		}
	}
	if len(rtts) > 1 {
		l.JitterMs = float64(int(jit/float64(len(rtts)-1)*100)) / 100
	}
	sorted := append([]float64(nil), rtts...)
	sort.Float64s(sorted)
	l.MinMs, l.MedianMs = sorted[0], sorted[len(sorted)/2]
	l.AvgMs = float64(int(sum/float64(len(rtts))*100)) / 100
	return l
}

func abs(f float64) float64 {
	if f < 0 {
		return -f
	}
	return f
}
