// Package dnsengine runs the app's DNS Path engine: a local DNS listener (UDP and TCP)
// that forwards every query over encrypted DNS (DoH) to the configured upstreams, so the
// resolution path can't be poisoned or hijacked on the wire. The Xray controller starts
// and stops it from the config's bpbDnsEngine key (see core/xray); it is not bound with
// gomobile itself — the bound package is ./xray.
package dnsengine

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync"
	"time"
)

// Config is the bpbDnsEngine JSON: where to listen and which DoH upstreams to use.
type Config struct {
	Listen  string   `json:"listen"`
	Servers []string `json:"servers"`
}

// Engine is a running DNS-to-DoH forwarder.
type Engine struct {
	udp    net.PacketConn
	tcp    net.Listener
	cfg    Config
	client *http.Client
	wg     sync.WaitGroup
	done   chan struct{}
}

// StartJSON starts the engine from its config JSON (see Config). Empty fields fall back
// to 127.0.0.1:1053 and the public Cloudflare / Google DoH resolvers.
func StartJSON(configJSON string) (*Engine, error) {
	var cfg Config
	if err := json.Unmarshal([]byte(configJSON), &cfg); err != nil {
		return nil, fmt.Errorf("dns engine config: %w", err)
	}
	if cfg.Listen == "" {
		cfg.Listen = "127.0.0.1:1053"
	}
	if len(cfg.Servers) == 0 {
		cfg.Servers = []string{
			"https://cloudflare-dns.com/dns-query",
			"https://dns.google/dns-query",
		}
	}
	udp, err := net.ListenPacket("udp", cfg.Listen)
	if err != nil {
		return nil, fmt.Errorf("dns engine udp listen: %w", err)
	}
	// An ephemeral UDP port (":0", used by tests) becomes the TCP port too, so both
	// transports answer on one address the way DNS expects.
	if host, port, splitErr := net.SplitHostPort(cfg.Listen); splitErr == nil && port == "0" {
		if udpAddr, isUDP := udp.LocalAddr().(*net.UDPAddr); isUDP {
			cfg.Listen = net.JoinHostPort(host, fmt.Sprint(udpAddr.Port))
		}
	}
	tcp, err := net.Listen("tcp", cfg.Listen)
	if err != nil {
		_ = udp.Close()
		return nil, fmt.Errorf("dns engine tcp listen: %w", err)
	}
	e := &Engine{
		udp: udp,
		tcp: tcp,
		cfg: cfg,
		client: &http.Client{
			Timeout: 5 * time.Second,
			Transport: &http.Transport{
				IdleConnTimeout: 30 * time.Second,
			},
		},
		done: make(chan struct{}),
	}
	e.wg.Add(2)
	go e.serveUDP()
	go e.serveTCP()
	return e, nil
}

// Stop shuts the listeners down and waits for the serve loops. Safe on nil and on a
// second call.
func (e *Engine) Stop() {
	if e == nil {
		return
	}
	select {
	case <-e.done:
		return
	default:
		close(e.done)
	}
	_ = e.udp.Close()
	_ = e.tcp.Close()
	e.wg.Wait()
}

// forward sends the query to each DoH upstream in turn and returns the first answer.
func (e *Engine) forward(query []byte) []byte {
	for _, server := range e.cfg.Servers {
		ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, server, bytes.NewReader(query))
		if err != nil {
			cancel()
			continue
		}
		req.Header.Set("Content-Type", "application/dns-message")
		req.Header.Set("Accept", "application/dns-message")
		resp, err := e.client.Do(req)
		if err != nil {
			cancel()
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(resp.Body, 65535))
		_ = resp.Body.Close()
		cancel()
		if readErr == nil && resp.StatusCode == http.StatusOK && len(body) >= 12 {
			return body
		}
	}
	return nil
}

func (e *Engine) serveUDP() {
	defer e.wg.Done()
	buf := make([]byte, 65535)
	for {
		n, addr, err := e.udp.ReadFrom(buf)
		if err != nil {
			select {
			case <-e.done:
				return
			default:
				continue
			}
		}
		query := make([]byte, n)
		copy(query, buf[:n])
		go func() {
			if answer := e.forward(query); answer != nil {
				_, _ = e.udp.WriteTo(answer, addr)
			}
		}()
	}
}

func (e *Engine) serveTCP() {
	defer e.wg.Done()
	for {
		conn, err := e.tcp.Accept()
		if err != nil {
			select {
			case <-e.done:
				return
			default:
				continue
			}
		}
		e.wg.Add(1)
		go func() {
			defer e.wg.Done()
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
			var lenBuf [2]byte
			if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
				return
			}
			size := int(lenBuf[0])<<8 | int(lenBuf[1])
			if size < 12 || size > 65535 {
				return
			}
			query := make([]byte, size)
			if _, err := io.ReadFull(conn, query); err != nil {
				return
			}
			answer := e.forward(query)
			if answer == nil || len(answer) > 65535 {
				return
			}
			out := make([]byte, 2+len(answer))
			out[0] = byte(len(answer) >> 8)
			out[1] = byte(len(answer))
			copy(out[2:], answer)
			_, _ = conn.Write(out)
		}()
	}
}
