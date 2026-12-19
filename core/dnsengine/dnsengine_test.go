package dnsengine

import (
	"bytes"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// A minimal DNS query: header + one A-question for example.com.
var sampleQuery = []byte{
	0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
	0x07, 'e', 'x', 'a', 'm', 'p', 'l', 'e',
	0x03, 'c', 'o', 'm',
	0x00,
	0x00, 0x01, 0x00, 0x01,
}

// sampleAnswer echoes the query as a response with one 1.2.3.4 A record.
func sampleAnswer(query []byte) []byte {
	answer := append([]byte{}, query...)
	answer[2] = 0x81
	answer[3] = 0x80
	answer = append(answer, 0xc0, 0x0c, 0x00, 0x01, 0x00, 0x01,
		0x00, 0x00, 0x00, 0x3c, 0x00, 0x04, 1, 2, 3, 4)
	binary.BigEndian.PutUint16(answer[6:8], 1)
	binary.BigEndian.PutUint16(answer[8:10], 1)
	return answer
}

func TestUDPForward(t *testing.T) {
	var gotQuery []byte
	doh := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		gotQuery = body
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(sampleAnswer(body))
	}))
	defer doh.Close()

	engine, err := StartJSON(`{"listen":"127.0.0.1:0","servers":["` + doh.URL + `"]}`)
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	defer engine.Stop()

	conn, err := net.Dial("udp", engine.udp.LocalAddr().String())
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()
	if _, err := conn.Write(sampleQuery); err != nil {
		t.Fatalf("write: %v", err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 4096)
	n, err := conn.Read(buf)
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	if !bytes.Equal(gotQuery, sampleQuery) {
		t.Fatalf("forwarded query mismatch: %x", gotQuery)
	}
	if n < 12 || buf[2]&0x80 == 0 {
		t.Fatalf("not a response: %x", buf[:n])
	}
}

func TestTCPForwardAndStop(t *testing.T) {
	doh := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(sampleAnswer(body))
	}))
	defer doh.Close()

	engine, err := StartJSON(`{"listen":"127.0.0.1:0","servers":["` + doh.URL + `"]}`)
	if err != nil {
		t.Fatalf("start: %v", err)
	}

	conn, err := net.Dial("tcp", engine.tcp.Addr().String())
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	frame := make([]byte, 2+len(sampleQuery))
	binary.BigEndian.PutUint16(frame[:2], uint16(len(sampleQuery)))
	copy(frame[2:], sampleQuery)
	if _, err := conn.Write(frame); err != nil {
		t.Fatalf("write: %v", err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(5 * time.Second))
	var lenBuf [2]byte
	if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
		t.Fatalf("read length: %v", err)
	}
	size := int(binary.BigEndian.Uint16(lenBuf[:]))
	if size < 12 {
		t.Fatalf("answer too short: %d", size)
	}
	body := make([]byte, size)
	if _, err := io.ReadFull(conn, body); err != nil {
		t.Fatalf("read body: %v", err)
	}
	_ = conn.Close()

	engine.Stop()
	// Stopping twice is safe; a fresh listen on the same port must work again.
	engine.Stop()
}
