package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
)

const path = "/v1/hosts/abcdefghijklmnopqrstuvwxyz"

func TestControlOrigins(t *testing.T) {
	for _, v := range []string{"wss://workspace.test/workspace/relay" + path, "wss://region.test" + path} {
		if !valid(v) {
			t.Fatalf("invalid allowed path %s", v)
		}
		for _, invalid := range []string{v + "/connect", v + "/accept/example", v + "#frag", v + "?token=x", v + "?", strings.Replace(v, "wss:", "ws:", 1), strings.Replace(v, "://", "://user@", 1), v + "a", strings.Replace(v, "/v1", "/%761", 1)} {
			if valid(invalid) {
				t.Fatalf("unexpected path %s", invalid)
			}
		}
	}
}
func listener(t *testing.T, handle func(*websocket.Conn)) (*httptest.Server, string) {
	t.Helper()
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, e := websocket.Accept(w, r, nil)
		if e != nil {
			return
		}
		defer c.CloseNow()
		handle(c)
	}))
	t.Cleanup(server.Close)
	return server, "wss" + server.URL[5:] + path
}
func TestRelays(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	s, target := listener(t, func(c *websocket.Conn) {
		if c.Write(ctx, websocket.MessageText, []byte("challenge")) != nil {
			return
		}
		for {
			typ, b, err := c.Read(ctx)
			if err != nil {
				return
			}
			if string(b) == "refuse" {
				c.Close(4401, "")
				return
			}
			if string(b) == "binary" {
				c.Write(ctx, websocket.MessageBinary, []byte("invalid"))
				return
			}
			if c.Write(ctx, typ, b) != nil {
				return
			}
		}
	})
	r, w := io.Pipe()
	out := make(chan event, 64)
	sent := json.NewEncoder(w)
	finished := make(chan struct{})
	h := hub{http: s.Client(), interval: 50 * time.Millisecond, timeout: time.Second, emit: func(e event) { out <- e }}
	go func() { h.run(ctx, r); close(finished) }()
	defer w.Close()
	write := func(id uint32, kind, data string) {
		t.Helper()
		if e := sent.Encode(command{ID: id, Kind: kind, Data: data}); e != nil {
			t.Fatal(e)
		}
	}
	expect := func(id uint32, kind, data string) event {
		t.Helper()
		select {
		case e := <-out:
			if e.ID != id || e.Kind != kind || e.Data != data {
				t.Fatalf("want %v %v %v got %+v", id, kind, data, e)
			}
			return e
		case <-ctx.Done():
			t.Fatal("timeout waiting for " + kind)
			return event{}
		}
	}
	for id := uint32(1); id <= 3; id++ {
		write(id, "open", target)
		expect(id, "open", "")
		expect(id, "message", "challenge")
	}
	write(2, "send", "hello\n世界")
	expect(2, "message", "hello\n世界")
	write(1, "send", "refuse")
	if e := expect(1, "closed", ""); e.Code != 4401 {
		t.Fatal(e)
	}
	write(3, "send", "binary")
	if e := expect(3, "closed", ""); e.Code != 1003 {
		t.Fatal(e)
	}
	write(2, "send", "hello again")
	expect(2, "message", "hello again")
	write(2, "close", "")
	expect(2, "closed", "")
	w.Close()
	select {
	case <-finished:
	case <-ctx.Done():
		t.Fatal("did not shut down")
	}
}
func TestTLSAndRedirect(t *testing.T) {
	var follow atomic.Int32
	s := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != path {
			follow.Add(1)
		}
		http.Redirect(w, r, "/elsewhere", http.StatusFound)
	}))
	defer s.Close()
	h := hub{http: client(""), interval: time.Second, timeout: time.Second, emit: func(e event) { t.Errorf("unexpected success %v", e) }}
	if h.dial(context.Background(), 1, "wss"+s.URL[5:]+path, conn{}) != 1006 {
		t.Fatal("untrusted server")
	}
	h.http.Transport = s.Client().Transport
	if h.dial(context.Background(), 1, "wss"+s.URL[5:]+path, conn{}) != 1006 || follow.Load() != 0 {
		t.Fatal("followed redirect")
	}
}
func TestHeartbeat(t *testing.T) {
	for _, responsive := range []bool{false, true} {
		t.Run(fmt.Sprint(responsive), func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()
			start := make(chan struct{})
			s, target := listener(t, func(c *websocket.Conn) {
				if responsive {
					c.Read(ctx)
				} else {
					<-ctx.Done()
				}
			})
			h := hub{http: s.Client(), interval: 40 * time.Millisecond, timeout: 120 * time.Millisecond, emit: func(e event) {
				if e.Kind == "open" {
					close(start)
				}
			}}
			done := make(chan int, 1)
			go func() { done <- h.dial(ctx, 1, target, conn{}) }()
			select {
			case <-start:
			case <-ctx.Done():
				t.Fatal("never opened")
			}
			select {
			case code := <-done:
				if responsive || code != 1006 {
					t.Fatalf("unexpected close %d", code)
				}
			case <-time.After(560 * time.Millisecond):
				if !responsive {
					t.Fatal("silent transport not dropped")
				}
			}
		})
	}
}

func TestLocalAuthority(t *testing.T) {
	for str, want := range map[string]string{
		"https://origin.test": "origin.test:443", "https://origin.test:8443": "origin.test:8443",
		"http://origin.test": "", "https://example@origin.test": "", "https://origin.test/path": "", "": ""} {
		if got := localAuthority(str); got != want {
			t.Fatalf("%q matched %q", str, got)
		}
	}
}

func TestWorkspaceBridge(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	server, target := listener(t, func(c *websocket.Conn) {
		c.SetReadLimit(65541)
		for {
			typ, data, err := c.Read(ctx)
			if err != nil {
				return
			}
			if typ == websocket.MessageText {
				switch string(data) {
				case "short":
					typ, data = websocket.MessageBinary, make([]byte, 4)
				case "long":
					typ, data = websocket.MessageBinary, make([]byte, 65542)
				case "overlong text":
					data = make([]byte, 65537)
				}
			}
			if c.Write(ctx, typ, data) != nil {
				return
			}
		}
	})
	r, w := io.Pipe()
	defer w.Close()
	out := make(chan event, 8)
	h := hub{http: server.Client(), interval: time.Second, timeout: time.Second, emit: func(e event) { out <- e }}
	go h.run(ctx, r)
	sent := json.NewEncoder(w)
	var id uint32
	write := func(m command) {
		t.Helper()
		m.ID = id
		if err := sent.Encode(m); err != nil {
			t.Fatal(err)
		}
	}
	writeFrame := func(data []byte) {
		t.Helper()
		write(command{Kind: "binary", Size: len(data)})
		if _, err := w.Write(data); err != nil {
			t.Fatal(err)
		}
	}
	next := func() event {
		t.Helper()
		select {
		case e := <-out:
			if e.ID != id {
				t.Fatalf("event on connection %d, want %d", e.ID, id)
			}
			return e
		case <-ctx.Done():
			t.Fatal("missing event")
			return event{}
		}
	}
	open := func(enabled bool) {
		t.Helper()
		id++
		write(command{Kind: "open", Data: target, WorkspaceBridge: enabled})
		if e := next(); e.Kind != "open" || e.WorkspaceBridge != enabled {
			t.Fatal("wrong bridge capability")
		}
	}
	open(true)
	for _, size := range []int{5, 65541} {
		data := bytes.Repeat([]byte{0xff}, size)
		copy(data, "\n{}\n")
		writeFrame(data)
		ack, echo := next(), next()
		if echo.Kind == "written" {
			ack, echo = echo, ack
		}
		if ack.Kind != "written" || echo.Kind != "binary" || !bytes.Equal(echo.Frame, data) {
			t.Fatalf("missing acknowledgement or wrong echo for %d bytes", size)
		}
	}
	text := strings.Repeat("x", 65536)
	write(command{Kind: "send", Data: text})
	if e := next(); e.Kind != "message" || e.Data != text {
		t.Fatal("maximum text failed")
	}
	for _, probe := range []string{"short", "long", "overlong text"} {
		write(command{Kind: "send", Data: probe})
		if next().Kind != "closed" {
			t.Fatalf("accepted %s from network", probe)
		}
		open(true)
	}
	write(command{Kind: "send", Data: strings.Repeat("x", 65537)})
	if next().Kind != "closed" {
		t.Fatal("accepted overlong pipe text")
	}
	open(false)
	writeFrame(make([]byte, 5))
	if next().Kind != "closed" {
		t.Fatal("accepted binary without opt-in")
	}
	open(true)
	write(command{Kind: "binary", Size: 65542})
	if next().Kind != "closed" {
		t.Fatal("accepted overlong pipe frame")
	}
}
