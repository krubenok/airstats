// AirStats Agent is a read-only, request-driven loopback service. Remote
// transport, identity and access policy belong to Tailscale Serve.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"runtime"
	"sync"
	"time"
)

type counters struct{ busy, total uint64 }
type snapshot struct {
	Version int      `json:"version"`
	OS      string   `json:"os"`
	CPU     *float64 `json:"cpu,omitempty"`
	Memory  *float64 `json:"memory,omitempty"`
	Disk    *float64 `json:"disk,omitempty"`
	Uptime  *uint64  `json:"uptime,omitempty"`
}

func used(total, available uint64) *float64 {
	if total == 0 || available > total {
		return nil
	}
	value := float64(total-available) / float64(total)
	return &value
}

func load(a, b counters) *float64 {
	if b.total <= a.total || b.busy < a.busy || b.busy-a.busy > b.total-a.total {
		return nil
	}
	value := float64(b.busy-a.busy) / float64(b.total-a.total)
	return &value
}

type service struct {
	mu       sync.Mutex
	previous counters
	sampled  time.Time
	data     []byte
	readCPU  func() counters
	collect  func() snapshot
}

// Collapse concurrent viewers into one read. After a long idle gap use
// a short fresh interval instead of showing the average since last login.
func (s *service) sample() []byte {
	s.mu.Lock()
	defer s.mu.Unlock()
	age := time.Since(s.sampled)
	if age < 2*time.Second {
		return s.data
	}
	if age > 30*time.Second {
		s.previous = s.readCPU()
		time.Sleep(200 * time.Millisecond)
	}
	next := s.readCPU()
	m := s.collect()
	m.Version = 1
	m.OS = runtime.GOOS
	if s.previous.total > 0 {
		m.CPU = load(s.previous, next)
	}
	s.previous = next
	s.sampled = time.Now()
	s.data, _ = json.Marshal(m)
	return s.data
}

func (s *service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// No cross-origin browser access, HTML, URL parameters or request bodies.
	if r.Method != "GET" || r.RequestURI != "/v1/stats" || r.Header.Get("X-AirStats") != "1" || r.Header.Get("Origin") != "" || r.ContentLength != 0 {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Write(s.sample())
}

func main() {
	child := flag.Bool("parent-pipe", false, "exit when the owning AirStats process closes stdin")
	flag.Parse()
	l, err := net.Listen("tcp4", "127.0.0.1:9473")
	if err != nil {
		log.Fatal(err)
	}
	srv := http.Server{Handler: &service{readCPU: cpu, collect: collect}, ReadHeaderTimeout: 3 * time.Second, WriteTimeout: 5 * time.Second, IdleTimeout: 20 * time.Second, MaxHeaderBytes: 4096}
	if *child {
		go func() { io.Copy(io.Discard, os.Stdin); srv.Close() }()
	}
	fmt.Println("Listening on http://127.0.0.1:9473")
	if err := srv.Serve(l); err != http.ErrServerClosed {
		log.Fatal(err)
	}
}
