//go:build !windows

package daemon

func netshPath() string { return "netsh" } // never called outside Windows
