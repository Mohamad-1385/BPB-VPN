// Package singbox runs sing-box as an internal helper of the app's Xray runner (see
// core/xray): one local SOCKS inbound that Xray dials as its proxy outbound, with a
// TUIC or AnyTLS outbound on the other side. The app builds the full sing-box JSON
// config; this package only parses it, starts the box and stops it with the
// controller. Not bound with gomobile itself — the bound package is ./xray.
package singbox

import (
	"context"
	"encoding/json"
	"fmt"
	"sync"

	"github.com/sagernet/sing-box/box"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/tuic"
)

// Instance is a running sing-box box.
type Instance struct {
	mu     sync.Mutex
	box    *box.Box
	closed bool
}

// StartJSON starts sing-box from a full config JSON object (log/inbounds/outbounds/route…).
// The include registries are built here instead of relying on the with_quic build tag:
// socks and AnyTLS come from include's core registry, TUIC is registered on top.
func StartJSON(configJSON string) (*Instance, error) {
	if configJSON == "" {
		return nil, fmt.Errorf("sing-box: empty config")
	}
	var opt option.Options
	if err := json.Unmarshal([]byte(configJSON), &opt); err != nil {
		return nil, fmt.Errorf("sing-box config: %w", err)
	}
	outReg := include.OutboundRegistry()
	tuic.RegisterOutbound(outReg)
	ctx := box.Context(
		context.Background(),
		include.InboundRegistry(),
		outReg,
		include.EndpointRegistry(),
		include.DNSTransportRegistry(),
		include.ServiceRegistry(),
		include.CertificateProviderRegistry(),
	)
	instance, err := box.New(box.Options{Context: ctx, Options: opt})
	if err != nil {
		return nil, fmt.Errorf("sing-box init: %w", err)
	}
	if err := instance.PreStart(); err != nil {
		return nil, fmt.Errorf("sing-box pre-start: %w", err)
	}
	if err := instance.Start(); err != nil {
		return nil, fmt.Errorf("sing-box start: %w", err)
	}
	return &Instance{box: instance}, nil
}

// Stop closes the instance. Safe on nil and on a second call.
func (i *Instance) Stop() {
	if i == nil {
		return
	}
	i.mu.Lock()
	defer i.mu.Unlock()
	if i.closed {
		return
	}
	i.closed = true
	_ = i.box.Close()
}
