// Package netutil has small host-network helpers shared by client and node.
package netutil

import "os"

// IPv6Available reports whether the kernel has an IPv6 stack at all. When it
// does not, no IPv6 traffic can exist, so there is nothing to tunnel or leak.
func IPv6Available() bool {
	_, err := os.Stat("/proc/net/if_inet6")
	return err == nil
}
