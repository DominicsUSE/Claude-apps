package main

import "testing"

func TestControlURLNeedsTLS(t *testing.T) {
	for u, ok := range map[string]bool{
		"":                         true,
		"https://vpn.example:8443": true,
		"http://vpn.example:8443":  false,
		"HTTP://vpn.example":       false,
		"vpn.example:8443":         false,
	} {
		if err := checkControlURL(u); (err == nil) != ok {
			t.Errorf("%q: err=%v", u, err)
		}
	}
}
