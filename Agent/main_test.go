package main

import (
	"encoding/json"
	"net/http/httptest"
	"sync"
	"testing"
	"time"
)

func TestCounters(t *testing.T) {
	if used(0, 0) != nil || used(1, 2) != nil || *used(10, 4) != 0.6 {
		t.Fatal("capacity")
	}
	a := counters{20, 100}
	for _, b := range []counters{{20, 100}, {19, 150}, {22, 101}, {0, 1}} {
		if load(a, b) != nil {
			t.Fatal("invalid delta", b)
		}
	}
	if *load(a, counters{30, 140}) != .25 {
		t.Fatal("busy fraction")
	}
}

func TestRequestBoundary(t *testing.T) {
	s := service{}
	for _, test := range []struct{ method, path, header, origin string }{
		{"POST", "/v1/stats", "1", ""}, {"GET", "/v1/stats", "", ""}, {"GET", "/v1/stats", "1", "https://example.com"},
		{"GET", "/v1/stats?details", "1", ""}, {"GET", "/", "1", ""},
	} {
		r := httptest.NewRequest(test.method, test.path, nil)
		r.Header.Set("X-AirStats", test.header)
		r.Header.Set("Origin", test.origin)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != 404 {
			t.Fatal(test, w.Code)
		}
	}
}

func TestRequestCoalescing(t *testing.T) {
	reads := 0
	s := service{readCPU: func() counters { reads++; return counters{uint64(reads), uint64(reads * 2)} }, collect: func() snapshot { return snapshot{} }}
	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			r := httptest.NewRequest("GET", "/v1/stats", nil)
			r.Header.Set("X-AirStats", "1")
			w := httptest.NewRecorder()
			s.ServeHTTP(w, r)
			var m snapshot
			if w.Code != 200 || w.Header().Get("Cache-Control") != "no-store" || json.Unmarshal(w.Body.Bytes(), &m) != nil || m.Version != 1 || m.CPU == nil || *m.CPU != .5 {
				t.Error(w.Body.String())
			}
		}()
	}
	wg.Wait()
	if reads != 2 {
		t.Fatal(reads)
	}
	s.sampled = time.Now().Add(-3 * time.Second)
	s.sample()
	if reads != 3 {
		t.Fatal(reads)
	}
}

func TestNative(t *testing.T) {
	m := collect()
	if cpu().total == 0 || m.Memory == nil || m.Disk == nil || m.Uptime == nil {
		t.Fatalf("missing native reading %+v", m)
	}
}

func BenchmarkSample(b *testing.B) {
	for i := 0; i < b.N; i++ {
		cpu()
		collect()
	}
}
