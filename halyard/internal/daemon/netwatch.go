package daemon

import (
	"context"
	"os/exec"
	"runtime"
	"strings"
	"time"
)

// currentSSID returns the Wi-Fi network name, or "" when not on Wi-Fi. It
// is used only to compare against the trusted list and is never stored or
// sent anywhere in readable form.
func currentSSID() string {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	switch runtime.GOOS {
	case "windows":
		// Full path from the system, not PATH or the environment: the
		// service runs as SYSTEM, and a lookup could find a netsh.exe in a
		// folder an ordinary user can write.
		out, err := exec.CommandContext(ctx, netshPath(), "wlan", "show", "interfaces").Output() // #nosec G204 G702 -- fixed system path
		if err != nil {
			return ""
		}
		connected := false
		ssid := ""
		for _, line := range strings.Split(string(out), "\n") {
			k, v, ok := strings.Cut(line, ":")
			if !ok {
				continue
			}
			k, v = strings.TrimSpace(k), strings.TrimSpace(v)
			switch k {
			case "State":
				connected = strings.EqualFold(v, "connected")
			case "SSID":
				ssid = v
			}
		}
		if connected {
			return ssid
		}
		return ""
	case "linux":
		if out, err := exec.CommandContext(ctx, "iwgetid", "-r").Output(); err == nil {
			return strings.TrimSpace(string(out))
		}
		if out, err := exec.CommandContext(ctx, "nmcli", "-t", "-f", "active,ssid", "dev", "wifi").Output(); err == nil {
			for _, line := range strings.Split(string(out), "\n") {
				if s, ok := strings.CutPrefix(line, "yes:"); ok {
					return s
				}
			}
		}
	}
	return ""
}
