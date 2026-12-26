// Tutti's optional application channel extension for the standalone AGPL-3.0 relay.
// The browser speaks the normal encrypted device protocol. Nothing below interprets
// an application payload, opens a target socket, or makes an admission decision.
package relay

import (
	"encoding/binary"
	"encoding/json"
	"os"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
)

const (
	bridgeOpen byte = 1 + iota
	bridgeData
	bridgeEnd
	bridgeCredit
)

const (
	bridgeHeader     = 5
	bridgeWindow     = 32
	bridgeBatch      = 8
	bridgeDataSlots  = 128
	bridgeCapacity   = 256
	bridgeMaxStreams = 32
)

// Connections that did not agree to v1 continue to use ordinary accept sockets.
func requestsBridge(data []byte) bool {
	var offer struct {
		Version string `json:"tuttiBridge"`
	}
	return json.Unmarshal(data, &offer) == nil && offer.Version == "v1"
}

type hostBridge struct {
	next     uint32
	streams  map[uint32]*socket // only under Relay.mu
	slots    chan struct{}
	renewing bool
	renewals []pendingRenewal
}

// The device's single reader and writer have separate windows. A stuck browser
// can exhaust its own credits but never block the shared host reader.
type deviceBridge struct {
	closedByController bool // Only under Relay.mu.
	id                 uint32
	controller         *socket
	input              chan struct{}
	pending            chan []byte
	outgoing           atomic.Int32
	sinceAck           int // only the browser's writer
}

func (s *socket) welcome(data []byte) {
	if os.Getenv("TUTTI_RELAY_BRIDGE") == "0" || !requestsBridge(data) {
		s.trySend(websocket.MessageText, msgReady)
		return
	}
	s.bridge = &hostBridge{streams: make(map[uint32]*socket), slots: make(chan struct{}, bridgeDataSlots)}
	s.conn.SetReadLimit(MaxMessage + bridgeHeader)
	s.trySend(websocket.MessageText, []byte(`{"type":"ready","tuttiBridge":"v1"}`))
}

func makeBridgeFrame(kind byte, id uint32, data []byte) frame {
	out := make([]byte, len(data)+bridgeHeader)
	out[0] = kind
	binary.BigEndian.PutUint32(out[1:], id)
	copy(out[bridgeHeader:], data)
	return frame{typ: websocket.MessageBinary, data: out}
}

// Called after both grants and the host generation have been checked. Lifecycle
// frames have reserved space so neither an approval nor a close waits under mu.
func (r *Relay) attachBridge(s, host *socket, own Grant, features []string, data []byte) bool {
	b := host.bridge
	if b == nil || !requestsBridge(data) || b.next == ^uint32(0) || len(b.streams) >= bridgeMaxStreams ||
		len(host.workspaceOut) >= bridgeCapacity-bridgeDataSlots-bridgeMaxStreams-1 {
		return false
	}
	b.next++
	d := &deviceBridge{id: b.next, controller: host, input: make(chan struct{}, bridgeWindow), pending: make(chan []byte, bridgeBatch)}
	b.streams[d.id] = s
	s.flow = d
	go s.forwardBridge()
	s.state, s.grant, s.own, s.via, s.features = joined, host.grant, own, host, features
	host.workspaceOut <- makeBridgeFrame(bridgeOpen, d.id, nil)
	r.deadline(s, r.opts.JoinTimeout, CloseTimeout)
	s.trySend(websocket.MessageText, msgJoined)
	if r.draining && hasDrain(s) {
		s.trySend(websocket.MessageText, msgDrain)
	}
	return true
}

func (s *socket) endBridge() {
	d := s.flow
	if d == nil {
		return
	}
	host := d.controller
	delete(host.bridge.streams, d.id)
	if !host.ended && !d.closedByController {
		// Opening above accounts for each stream's one remaining end notification.
		select {
		case host.workspaceOut <- makeBridgeFrame(bridgeEnd, d.id, nil):
		default:
			host.close(CloseGoingAway)
		}
	}
}

// A full workspace queue backs up only device readers. Text ping, renew and
// drain messages use the control queue with priority over this one.
func (s *socket) toController(kind byte, data []byte) {
	d := s.flow
	host := d.controller
	if kind == bridgeData {
		select {
		case d.input <- struct{}{}:
		case <-s.dead:
			return
		case <-host.dead:
			return
		}
	}
	slots := host.bridge.slots
	select {
	case slots <- struct{}{}:
	case <-s.dead:
		return
	case <-host.dead:
		return
	}
	select {
	case host.workspaceOut <- makeBridgeFrame(kind, d.id, data):
	case <-s.dead:
		<-slots
	case <-host.dead:
		<-slots
	}
}

func (s *socket) writeBridge(f frame) bool {
	if f.data[0] == bridgeData || f.data[0] == bridgeCredit {
		<-s.bridge.slots
	}
	return s.writeFrame(f)
}

// Only grant more delivery credit after actual writes to the device.
func (s *socket) deliveredBridge() {
	d := s.flow
	if d == nil {
		return
	}
	d.sinceAck++
	if d.sinceAck == bridgeBatch {
		d.sinceAck = 0
		d.outgoing.Add(-bridgeBatch)
		s.toController(bridgeCredit, nil)
	}
}

// Called with Relay.mu held. A frame left in flight when its device closed
// cannot be reassigned: identifiers are never reused on one control connection.
func (r *Relay) fromController(host *socket, data []byte) {
	if len(data) < bridgeHeader || len(data) > MaxMessage+bridgeHeader {
		r.end(host, CloseMalformed, CloseNormal)
		return
	}
	kind := data[0]
	id := binary.BigEndian.Uint32(data[1:5])
	payload := data[bridgeHeader:]
	if id == 0 || id > host.bridge.next || kind < bridgeData || kind > bridgeCredit ||
		(kind == bridgeData) != (len(payload) > 0) {
		r.end(host, CloseMalformed, CloseNormal)
		return
	}
	s := host.bridge.streams[id]
	if s == nil {
		return
	}
	d := s.flow
	switch kind {
	case bridgeEnd:
		d.closedByController = true
		r.end(s, CloseNormal, CloseNormal)
	case bridgeCredit:
		if len(d.input) < bridgeBatch {
			r.end(s, CloseMalformed, CloseNormal)
			return
		}
		for i := 0; i < bridgeBatch; i++ {
			<-d.input
		}
	case bridgeData:
		if d.outgoing.Add(1) > bridgeWindow {
			r.end(s, CloseTooMany, CloseNormal)
			return
		}
		if !s.live {
			s.live = true
			r.stopTimer(s)
		}
		s.trySend(websocket.MessageBinary, payload)
	}
}

// A small read-ahead lets a paused device's close reach the reader even when its
// last message cannot yet be forwarded. Do not hold a full queue indefinitely.
func (s *socket) offerBridge(data []byte) {
	select {
	case s.flow.pending <- data:
		return
	case <-s.dead:
		return
	default:
	}
	deadline := time.NewTimer(writeTimeout)
	defer deadline.Stop()
	select {
	case s.flow.pending <- data:
	case <-s.dead:
	case <-deadline.C:
		s.close(CloseTimeout)
	}
}

func (s *socket) forwardBridge() {
	for {
		select {
		case <-s.dead:
			return
		case data := <-s.flow.pending:
			s.toController(bridgeData, data)
		}
	}
}

type pendingRenewal struct {
	credential string
	since      uint64
}

// Preserve authentication order. While a renewal is pending, the existing
// grant still expires on its original deadline and can be revoked at any time.
func (r *Relay) enqueueRenewal(s *socket, credential string) {
	b := s.bridge
	if len(b.renewals) >= 4 {
		r.end(s, CloseTooMany, CloseNormal)
		return
	}
	b.renewals = append(b.renewals, pendingRenewal{credential, r.revoked})
	if b.renewing {
		return
	}
	b.renewing = true
	go func() {
		r.mu.Lock()
		defer r.mu.Unlock()
		for !s.ended && len(b.renewals) > 0 {
			next := b.renewals[0]
			b.renewals = b.renewals[1:]
			r.renewController(s, next.credential, next.since)
		}
		b.renewing = false
		b.renewals = nil
	}()
}
