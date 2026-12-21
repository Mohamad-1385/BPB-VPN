// Package pathguard runs the app's path-guard engine: a live TCP health picture of
// the connection's server pool, served on a local endpoint the app polls while
// connected. When every target stops answering, the app re-prepares the subscription
// and switches to a healthy server instead of sitting on a dead path — the "cut out
// and heal" half of the no-disconnect promise. Started and stopped with the Xray
// controller from the config's bpbPathGuard key; not bound with gomobile itself.
package pathguard

import (
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"sync"
	"time"
)

// Config is the bpbPathGuard JSON: where to serve the health state and which
// server endpoints to probe.
type Config struct {
	Listen     string   `json:"listen"`
	IntervalMs int      `json:"intervalMs"`
	Targets    []Target `json:"targets"`
}

// Target is one server of the pool, tagged like the outbound it backs (proxy-0…).
type Target struct {
	Tag  string `json:"tag"`
	Host string `json:"host"`
	Port int    `json:"port"`
}

type health struct {
	Ok  bool    `json:"ok"`
	Rtt float64 `json:"rttMs"`
	At  int64   `json:"at"`
}

// Engine is a running guard.
type Engine struct {
	cfg      Config
	addr     string
	server   *http.Server
	mu       sync.Mutex
	state    map[string]health
	done     chan struct{}
	probes   sync.WaitGroup
	stopped  bool
}

// StartJSON starts the engine from its config JSON (see Config).
func StartJSON(configJSON string) (*Engine, error) {
	var cfg Config
	if err := json.Unmarshal([]byte(configJSON), &cfg); err != nil {
		return nil, fmt.Errorf("path guard config: %w", err)
	}
	if cfg.Listen == "" {
		cfg.Listen = "127.0.0.1:1055"
	}
	if cfg.IntervalMs <= 0 {
		cfg.IntervalMs = 15000
	}
	ln, err := net.Listen("tcp", cfg.Listen)
	if err != nil {
		return nil, fmt.Errorf("path guard listen: %w", err)
	}
	e := &Engine{
		cfg:   cfg,
		addr:  ln.Addr().String(),
		state: make(map[string]health, len(cfg.Targets)),
		done:  make(chan struct{}),
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/state", e.handleState)
	e.server = &http.Server{Handler: mux}
	go func() { _ = e.server.Serve(ln) }()
	go e.probeLoop()
	return e, nil
}

// Stop shuts the engine down. Safe on nil and on a second call.
func (e *Engine) Stop() {
	if e == nil {
		return
	}
	e.mu.Lock()
	if e.stopped {
		e.mu.Unlock()
		return
	}
	e.stopped = true
	e.mu.Unlock()
	close(e.done)
	_ = e.server.Close()
	e.probes.Wait()
}

func (e *Engine) handleState(w http.ResponseWriter, _ *http.Request) {
	e.mu.Lock()
	best := ""
	var bestRtt float64 = 1e18
	snapshot := make(map[string]health, len(e.state))
	for tag, h := range e.state {
		snapshot[tag] = h
		if h.Ok && h.Rtt < bestRtt {
			best, bestRtt = tag, h.Rtt
		}
	}
	e.mu.Unlock()
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"best":    best,
		"targets": snapshot,
	})
}

// probeLoop runs a probe round every interval until stopped.
func (e *Engine) probeLoop() {
	ticker := time.NewTicker(time.Duration(e.cfg.IntervalMs) * time.Millisecond)
	defer ticker.Stop()
	e.probeRound()
	for {
		select {
		case <-e.done:
			return
		case <-ticker.C:
			e.probeRound()
		}
	}
}

func (e *Engine) probeRound() {
	var wg sync.WaitGroup
	for _, t := range e.cfg.Targets {
		wg.Add(1)
		go func(t Target) {
			defer wg.Done()
			h := e.probe(t)
			e.mu.Lock()
			e.state[t.Tag] = h
			e.mu.Unlock()
		}(t)
	}
	wg.Wait()
}

// probe is one TCP connect: ok with its round-trip, or not ok after the timeout.
func (e *Engine) probe(t Target) health {
	start := time.Now()
	conn, err := net.DialTimeout("tcp", net.JoinHostPort(t.Host, fmt.Sprint(t.Port)), 2*time.Second)
	if err != nil {
		return health{Ok: false, At: time.Now().UnixMilli()}
	}
	_ = conn.Close()
	return health{
		Ok:  true,
		Rtt: float64(time.Since(start).Microseconds()) / 1000,
		At:  time.Now().UnixMilli(),
	}
}
