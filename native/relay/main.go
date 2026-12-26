// This worker owns TLS and WebSocket liveness only. The parent still signs
// challenges, checks the account lease and decides whether to reconnect.
package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"sync"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket"
)

const (
	maxText  = 65536
	minFrame = 5
	maxFrame = minFrame + maxText
	maxLinks = 12
)

var control = regexp.MustCompile("^(/workspace/relay)?/v1/hosts/[a-z2-7]{26}$")

func valid(target string) bool {
	u, err := url.Parse(target)
	return err == nil && len(target) <= 1024 && u.Scheme == "wss" && u.Hostname() != "" && u.User == nil && !u.ForceQuery && u.RawQuery == "" && u.Fragment == "" && u.RawPath == "" && control.MatchString(u.Path)
}

type command struct {
	ID              uint32 `json:"id"`
	Kind            string `json:"kind"`
	Data            string `json:"data"`
	WorkspaceBridge bool   `json:"workspaceBridge,omitempty"`
	Size            int    `json:"size,omitempty"`
}
type event struct {
	ID              uint32 `json:"id"`
	Kind            string `json:"kind"`
	Data            string `json:"data,omitempty"`
	Code            int    `json:"code,omitempty"`
	WorkspaceBridge bool   `json:"workspaceBridge,omitempty"`
	Frame           []byte `json:"frame,omitempty"`
}

func localAuthority(origin string) string {
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.Path != "" || u.User != nil || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" {
		return ""
	}
	port := u.Port()
	if port == "" {
		port = "443"
	}
	return net.JoinHostPort(u.Hostname(), port)
}

func client(origin string) *http.Client {
	local := localAuthority(origin)
	dialer := &net.Dialer{Timeout: 7 * time.Second, KeepAlive: 30 * time.Second}
	return &http.Client{
		Transport: &http.Transport{
			DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
				if address == local {
					_, port, _ := net.SplitHostPort(address)
					address = net.JoinHostPort("127.0.0.1", port)
				}
				return dialer.DialContext(ctx, network, address)
			},
			MaxResponseHeaderBytes: 32768,
			TLSHandshakeTimeout:    6 * time.Second,
			TLSClientConfig:        &tls.Config{MinVersion: tls.VersionTLS12, ClientSessionCache: tls.NewLRUClientSessionCache(16)},
		},
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
}

type packet struct {
	typ  websocket.MessageType
	data []byte
}

type conn struct {
	cancel     context.CancelFunc
	writes     chan packet
	bridgeBusy *atomic.Bool
}

type hub struct {
	http     *http.Client
	interval time.Duration
	timeout  time.Duration
	emit     func(event)
}

func (h hub) dial(ctx context.Context, id uint32, target string, link conn) int {
	opening, done := context.WithTimeout(ctx, 9*time.Second)
	c, response, err := websocket.Dial(opening, target, &websocket.DialOptions{HTTPClient: h.http, CompressionMode: websocket.CompressionDisabled})
	done()
	if err != nil {
		if response != nil && response.Body != nil {
			response.Body.Close()
		}
		return 1006
	}
	defer c.CloseNow()
	if ctx.Err() != nil {
		return 1000
	}
	bridge := link.bridgeBusy != nil
	if bridge {
		c.SetReadLimit(maxFrame)
	} else {
		c.SetReadLimit(maxText)
	}
	h.emit(event{ID: id, Kind: "open", WorkspaceBridge: bridge})
	var last atomic.Int64
	start := time.Now()
	stopped := make(chan int, 1)
	go func() {
		for {
			typ, b, err := c.Read(ctx)
			if err != nil {
				code := int(websocket.CloseStatus(err))
				if code < 1000 || code >= 5000 {
					code = 1006
				}
				stopped <- code
				return
			}
			last.Store(int64(time.Since(start)))
			switch {
			case typ == websocket.MessageText && len(b) <= maxText && utf8.Valid(b):
				h.emit(event{ID: id, Kind: "message", Data: string(b)})
			case bridge && typ == websocket.MessageBinary && len(b) >= minFrame:
				h.emit(event{ID: id, Kind: "binary", Frame: b})
			default:
				stopped <- 1003
				return
			}
		}
	}()
	timer := time.NewTimer(h.interval)
	defer timer.Stop()
	for {
		select {
		case code := <-stopped:
			return code
		case <-ctx.Done():
			return 1000
		case v := <-link.writes:
			deadline, finish := context.WithTimeout(ctx, h.timeout)
			err := c.Write(deadline, v.typ, v.data)
			finish()
			if err != nil {
				return 1006
			}
			if v.typ == websocket.MessageBinary {
				link.bridgeBusy.Store(false)
				h.emit(event{ID: id, Kind: "written"})
			}
		case <-timer.C:
			// An application ping normally suffices. Probe the transport independently
			// when the parent is busy or an intermediate link silently stops delivering.
			idle := time.Since(start) - time.Duration(last.Load())
			if idle < h.interval {
				timer.Reset(h.interval - idle)
				continue
			}
			deadline, finish := context.WithTimeout(ctx, h.timeout)
			err := c.Ping(deadline)
			finish()
			if err != nil {
				return 1006
			}
			timer.Reset(h.interval)
		}
	}
}

func (h hub) run(ctx context.Context, in io.Reader) {
	links := make(map[uint32]conn)
	var mu sync.Mutex
	var all sync.WaitGroup
	defer func() {
		mu.Lock()
		for _, c := range links {
			c.cancel()
		}
		mu.Unlock()
		all.Wait()
	}()
	s := bufio.NewReaderSize(in, 8*maxText)
	for {
		line, err := s.ReadSlice('\n')
		var m command
		if err != nil || json.Unmarshal(line, &m) != nil || m.ID == 0 {
			return
		}
		var frame []byte
		if m.Kind == "binary" {
			if m.Size < minFrame || m.Size > maxFrame {
				return
			}
			frame = make([]byte, m.Size)
			if _, err := io.ReadFull(s, frame); err != nil {
				return
			}
		}
		mu.Lock()
		c, exists := links[m.ID]
		switch m.Kind {
		case "open":
			if exists || !valid(m.Data) || len(links) >= maxLinks {
				mu.Unlock()
				return
			}
			child, cancel := context.WithCancel(ctx)
			c = conn{cancel: cancel, writes: make(chan packet, 16)}
			if m.WorkspaceBridge {
				c.bridgeBusy = new(atomic.Bool)
			}
			links[m.ID] = c
			all.Add(1)
			go func(id uint32, target string, link conn) {
				defer all.Done()
				defer link.cancel()
				code := h.dial(child, id, target, link)
				mu.Lock()
				delete(links, id)
				mu.Unlock()
				h.emit(event{ID: id, Kind: "closed", Code: code})
			}(m.ID, m.Data, c)
		case "close":
			if exists {
				c.cancel()
			}
		case "send", "binary":
			if !exists {
				break
			}
			var v packet
			if m.Kind == "binary" {
				if c.bridgeBusy == nil || !c.bridgeBusy.CompareAndSwap(false, true) {
					c.cancel()
					break
				}
				v = packet{websocket.MessageBinary, frame}
			} else {
				if len(m.Data) > maxText {
					c.cancel()
					break
				}
				v = packet{websocket.MessageText, []byte(m.Data)}
			}
			select {
			case c.writes <- v:
			default:
				c.cancel()
			}
		default:
			mu.Unlock()
			return
		}
		mu.Unlock()
	}
}

func main() {
	enc := json.NewEncoder(os.Stdout)
	enc.SetEscapeHTML(false)
	var mu sync.Mutex
	h := hub{http: client(os.Getenv("TUTTI_WORKSPACE_LOCAL_ORIGIN")), interval: 18 * time.Second, timeout: 9 * time.Second, emit: func(m event) {
		mu.Lock()
		defer mu.Unlock()
		if enc.Encode(m) != nil {
			os.Exit(1)
		}
	}}
	h.run(context.Background(), os.Stdin)
}
