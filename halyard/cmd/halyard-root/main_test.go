package main

import (
	"testing"
	"time"
)

// A restored older state still yields numbers above everything issued
// since, because counters follow the clock (red team B-5).
func TestCounterSurvivesRestore(t *testing.T) {
	t0 := time.Unix(1_800_000_000, 0)
	a := nextCounter(5, t0)
	b := nextCounter(a, t0)
	if a < 1_800_000_000 || b <= a {
		t.Fatalf("counters not monotonic: %d %d", a, b)
	}
	// Restore: state from before a and b, one minute later.
	if c := nextCounter(5, t0.Add(time.Minute)); c <= b {
		t.Fatalf("restored state reissued %d (already issued up to %d)", c, b)
	}
}
