// Tests for the standalone Tutti relay. Uses the upstream relay's own loopback harness.
package relay

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/binary"
	"github.com/coder/websocket"
	"testing"
	"time"
)

func bridgeSignIn(t *testing.T, h *harness, key string) *websocket.Conn {
	t.Helper()
	host := h.dial("/v1/hosts/" + h.id)
	host.SetReadLimit(MaxMessage + 5)
	nonce := readText(t, host)["nonce"]
	sendJSON(t, host, map[string]any{"type": "sign-in", "signature": Encode(ed25519.Sign(h.key, SignInText(h.origin, h.id, nonce))), "publicKey": Encode(h.key.Public().(ed25519.PublicKey)), "token": key, "tuttiBridge": "v1"})
	return host
}

func bridgeReady(t *testing.T, h *harness) *websocket.Conn {
	t.Helper()
	host := bridgeSignIn(t, h, "secret")
	if msg := readText(t, host); msg["type"] != "ready" || msg["tuttiBridge"] != "v1" {
		t.Fatalf("bridge not negotiated: %v", msg)
	}
	return host
}
func browser(t *testing.T, h *harness) *websocket.Conn {
	t.Helper()
	d := h.dial("/v1/hosts/" + h.id + "/connect")
	d.SetReadLimit(MaxMessage)
	sendJSON(t, d, map[string]any{"type": "connect", "features": []string{"drain"}, "tuttiBridge": "v1"})
	return d
}
func attach(t *testing.T, h *harness, host *websocket.Conn) (*websocket.Conn, uint32) {
	t.Helper()
	d := browser(t, h)
	id := receiveBridge(t, host, 1, 0, nil)
	if readText(t, d)["type"] != "joined" {
		t.Fatal("browser was not joined")
	}
	return d, id
}
func bridgeFrame(kind byte, id uint32, data ...byte) []byte {
	p := make([]byte, 5+len(data))
	p[0] = kind
	binary.BigEndian.PutUint32(p[1:5], id)
	copy(p[5:], data)
	return p
}
func receiveBridge(t *testing.T, host *websocket.Conn, kind byte, sid uint32, data []byte) uint32 {
	t.Helper()
	typ, p, err := read(t, host)
	if err != nil || typ != websocket.MessageBinary || len(p) < 5 || p[0] != kind {
		t.Fatalf("want frame %d, got type %v, %d bytes: %v", kind, typ, len(p), err)
	}
	id := binary.BigEndian.Uint32(p[1:5])
	if id == 0 || (sid != 0 && id != sid) || !bytes.Equal(data, p[5:]) {
		t.Fatalf("wrong stream or payload: stream=%d size=%d", id, len(p)-5)
	}
	return id
}
func receivePayload(t *testing.T, d *websocket.Conn, data []byte) {
	t.Helper()
	typ, p, err := read(t, d)
	if err != nil || typ != websocket.MessageBinary || !bytes.Equal(data, p) {
		t.Fatalf("expected %d bytes got %d: %v", len(data), len(p), err)
	}
}

func TestWorkspaceBridgeReuse(t *testing.T) {
	h := newHarness(t, Options{})
	host := bridgeReady(t, h)
	a, left := attach(t, h, host)
	b, right := attach(t, h, host)
	if left >= right || h.relay.Connections() != 3 {
		t.Fatal("expected one host socket for both browsers")
	}
	for n := 1; n <= 80; n++ {
		data := bytes.Repeat([]byte{byte(n)}, MaxMessage)
		send(t, a, websocket.MessageBinary, data)
		receiveBridge(t, host, 2, left, data)
		if n%8 == 0 {
			send(t, host, websocket.MessageBinary, bridgeFrame(4, left))
		}
		send(t, host, websocket.MessageBinary, bridgeFrame(2, right, data...))
		receivePayload(t, b, data)
		if n%8 == 0 {
			receiveBridge(t, host, 4, right, nil)
		}
	}
	a.CloseNow()
	receiveBridge(t, host, 3, left, nil)
	// Delayed traffic to a closed id cannot appear in its replacement.
	c, fresh := attach(t, h, host)
	if fresh <= right {
		t.Fatal("id reuse")
	}
	send(t, host, websocket.MessageBinary, bridgeFrame(2, left, 0))
	send(t, host, websocket.MessageBinary, bridgeFrame(2, fresh, 3))
	receivePayload(t, c, []byte{3})
	send(t, host, websocket.MessageBinary, bridgeFrame(3, right))
	expectClose(t, b, CloseNormal)
	send(t, c, websocket.MessageBinary, []byte{4})
	receiveBridge(t, host, 2, fresh, []byte{4})
}
func TestWorkspaceBridgeRequiresBothEnds(t *testing.T) {
	h := newHarness(t, Options{})
	first := h.ready()
	dev, accept := h.join(first, map[string]any{"type": "connect", "tuttiBridge": "v1"})
	send(t, dev, websocket.MessageBinary, []byte("ok"))
	receivePayload(t, accept, []byte("ok"))
	second := bridgeReady(t, h)
	dev, accept = h.join(second, map[string]any{"type": "connect"})
	send(t, accept, websocket.MessageBinary, []byte("old"))
	receivePayload(t, dev, []byte("old"))
}
func TestWorkspaceBridgeIsolation(t *testing.T) {
	h := newHarness(t, Options{MaxDevicesPerHost: 2})
	host := bridgeReady(t, h)
	a, left := attach(t, h, host)
	b, right := attach(t, h, host)
	expectClose(t, browser(t, h), CloseTooMany)
	for i := 0; i < 36; i++ {
		send(t, a, websocket.MessageBinary, []byte{byte(i)})
	}
	for i := 0; i < 32; i++ {
		receiveBridge(t, host, 2, left, []byte{byte(i)})
	}
	// Browser A ran out of credit. B and the host heartbeat still work.
	send(t, b, websocket.MessageBinary, []byte{3})
	receiveBridge(t, host, 2, right, []byte{3})
	send(t, host, websocket.MessageText, []byte(Ping))
	typ, p, err := read(t, host)
	if err != nil || typ != websocket.MessageText || string(p) != Pong {
		t.Fatalf("control stuck: %v", err)
	}
	send(t, host, websocket.MessageBinary, bridgeFrame(4, left))
	for i := 32; i < 36; i++ {
		receiveBridge(t, host, 2, left, []byte{byte(i)})
	}
	h.relay.Drain()
	if readText(t, host)["type"] != "drain" || readText(t, b)["type"] != "drain" {
		t.Fatal("missing drain")
	}
	h.relay.Revoke(func(g Grant) bool { return g == keyGrant("secret") })
	expectClose(t, b, CloseForbidden)
}
func TestWorkspaceBridgeRequiresAdmission(t *testing.T) {
	h := newHarness(t, Options{})
	expectClose(t, bridgeSignIn(t, h, "other"), CloseUnauthorized)
	expectClose(t, browser(t, h), CloseOffline)
}
func TestWorkspaceBridgeStaleController(t *testing.T) {
	h := newHarness(t, Options{})
	host := bridgeReady(t, h)
	a, _ := attach(t, h, host)
	newHost := bridgeReady(t, h)
	expectClose(t, a, CloseOffline)
	b, right := attach(t, h, newHost)
	send(t, newHost, websocket.MessageBinary, bridgeFrame(2, right, 4))
	receivePayload(t, b, []byte{4})
}
func TestWorkspaceBridgeTimeout(t *testing.T) {
	h := newHarness(t, Options{JoinTimeout: 120 * time.Millisecond})
	host := bridgeReady(t, h)
	a, id := attach(t, h, host)
	expectClose(t, a, CloseTimeout)
	receiveBridge(t, host, 3, id, nil)
}

func TestWorkspaceBridgeCloseWhilePaused(t *testing.T) {
	h := newHarness(t, Options{MaxDevicesPerHost: 1})
	host := bridgeReady(t, h)
	a, id := attach(t, h, host)
	send(t, host, websocket.MessageBinary, bridgeFrame(2, id, 1))
	receivePayload(t, a, []byte{1})
	for n := 0; n <= 32; n++ {
		send(t, a, websocket.MessageBinary, []byte{byte(n)})
	}
	for n := 0; n < 32; n++ {
		receiveBridge(t, host, 2, id, []byte{byte(n)})
	}
	a.CloseNow()
	until := time.Now().Add(time.Second)
	for h.relay.Stats().Pairs > 0 && time.Now().Before(until) {
		time.Sleep(time.Millisecond)
	}
	if h.relay.Stats().Pairs != 0 {
		t.Fatal("a disconnected reader retained its slot")
	}
	receiveBridge(t, host, 3, id, nil)
	b, newID := attach(t, h, host)
	send(t, host, websocket.MessageBinary, bridgeFrame(2, id, 1))
	send(t, host, websocket.MessageBinary, bridgeFrame(2, newID, 2))
	receivePayload(t, b, []byte{2})
}

type delayedRenewal struct {
	*keyAdmission
	started chan struct{}
	release chan struct{}
}

func (a *delayedRenewal) Renew(ctx context.Context, id string, g Grant, token string) (Grant, error) {
	close(a.started)
	select {
	case <-a.release:
		return a.keyAdmission.Renew(ctx, id, g, token)
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func TestWorkspaceBridgeSlowRenewal(t *testing.T) {
	for _, kind := range []string{"valid", "rejected", "revoked"} {
		t.Run(kind, func(t *testing.T) {
			admission := &delayedRenewal{&keyAdmission{key: "secret"}, make(chan struct{}), make(chan struct{})}
			h := newHarness(t, Options{Admission: admission})
			host := bridgeReady(t, h)
			a, id := attach(t, h, host)
			token := "secret"
			if kind == "rejected" {
				token = "invalid"
			}
			sendJSON(t, host, map[string]string{"type": "token", "token": token})
			select {
			case <-admission.started:
			case <-time.After(time.Second):
				t.Fatal("no renewal")
			}
			send(t, host, websocket.MessageBinary, bridgeFrame(2, id, 1))
			ctx, cancel := context.WithTimeout(context.Background(), time.Second)
			defer cancel()
			typ, data, err := a.Read(ctx)
			if kind == "revoked" {
				h.relay.Revoke(func(g Grant) bool { return g == keyGrant("secret") })
			}
			close(admission.release)
			if err != nil || typ != websocket.MessageBinary || !bytes.Equal(data, []byte{1}) {
				t.Fatal("valid current grant blocked by pending renewal")
			}
			switch kind {
			case "revoked":
				expectClose(t, a, CloseForbidden)
			case "rejected":
				expectClose(t, host, CloseUnauthorized)
				expectClose(t, a, CloseOffline)
			case "valid":
				send(t, a, websocket.MessageBinary, []byte{2})
				receiveBridge(t, host, 2, id, []byte{2})
			}
		})
	}
}

func TestWorkspaceBridgeShutdown(t *testing.T) {
	h := newHarness(t, Options{})
	host := bridgeReady(t, h)
	client, _ := attach(t, h, host)
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	done := make(chan struct{})
	go func() { h.relay.Shutdown(ctx); close(done) }()
	if readText(t, host)["type"] != "drain" || readText(t, client)["type"] != "drain" {
		t.Fatal("missing planned shutdown notification")
	}
	for _, path := range []string{"/v1/hosts/" + h.id + "/connect", "/v1/hosts/" + h.id} {
		if ws, code, err := h.dialFrom("test", path); err == nil || code != 503 {
			if ws != nil {
				ws.CloseNow()
			}
			t.Errorf("relay terminating but accepted a fresh socket, status %d", code)
		}
	}
	client.CloseNow()
	host.CloseNow()
	select {
	case <-done:
	case <-time.After(time.Second):
		t.Fatal("relay waiting after last client departed")
	}
}
