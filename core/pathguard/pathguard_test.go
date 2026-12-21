package pathguard

import (
	"encoding/json"
	"io"
	"net"
	"net/http"
	"testing"
	"time"
)

func TestStateEndpointAndProbes(t *testing.T) {
	// A live TCP endpoint one target can reach, and a dead port for the other.
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listener: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			_ = conn.Close()
		}
	}()
	livePort := ln.Addr().(*net.TCPAddr).Port

	engine, err := StartJSON(`{
		"listen": "127.0.0.1:0",
		"intervalMs": 50,
		"targets": [
			{"tag": "proxy-0", "host": "127.0.0.1", "port": ` + itoa(livePort) + `},
			{"tag": "proxy-1", "host": "127.0.0.1", "port": 1}
		]
	}`)
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	defer engine.Stop()

	// The first probe round runs before StartJSON returns; wait for the state to
	// show the live target healthy and the dead one not.
	deadline := time.Now().Add(3 * time.Second)
	var state map[string]any
	for time.Now().Before(deadline) {
		resp, err := http.Get("http://" + engine.addr + "/state")
		if err != nil {
			time.Sleep(50 * time.Millisecond)
			continue
		}
		body, _ := io.ReadAll(resp.Body)
		_ = resp.Body.Close()
		state = nil
		_ = json.Unmarshal(body, &state)
		if targets, ok := state["targets"].(map[string]any); ok {
			if live, ok := targets["proxy-0"].(map[string]any); ok && live["ok"] == true {
				if dead, ok := targets["proxy-1"].(map[string]any); ok && dead["ok"] == false {
					if state["best"] == "proxy-0" {
						return
					}
				}
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	t.Fatalf("state never showed the healthy target: %v", state)
}

func itoa(n int) string {
	b, _ := json.Marshal(n)
	return string(b)
}
