package main

import (
	"strings"
	"testing"
)

func TestReadAccountFromStdin(t *testing.T) {
	for in, want := range map[string]string{"1234 5678 9012 3456\n": "1234567890123456", "1234-5678-9012-3456": "1234567890123456"} {
		got, err := readAccount(strings.NewReader(in))
		if err != nil || got != want {
			t.Errorf("%q: %q %v", in, got, err)
		}
	}
	if _, err := readAccount(strings.NewReader("")); err == nil {
		t.Error("empty input accepted")
	}
}
