package main

import "testing"

func TestProcStat(t *testing.T) {
	if parseCPU("cpu 10 1 5 80 2 1 1 0 5 1") != (counters{18, 100}) {
		t.Fatal("guest or idle counted incorrectly")
	}
	if parseCPU("cpu 10 bad 5 80 2 1 1 0") != (counters{}) {
		t.Fatal("malformed")
	}
}
