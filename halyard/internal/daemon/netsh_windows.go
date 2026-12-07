//go:build windows

package daemon

import (
	"path/filepath"

	"golang.org/x/sys/windows"
)

func netshPath() string {
	dir, err := windows.GetSystemDirectory()
	if err != nil {
		dir = `C:\Windows\System32`
	}
	return filepath.Join(dir, "netsh.exe")
}
