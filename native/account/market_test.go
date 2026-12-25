package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

type loopback struct {
	port int
}

func (l loopback) RoundTrip(req *http.Request) (*http.Response, error) {
	if req.URL.Scheme != "https" || req.URL.Host != "www.kettu.sh" || req.URL.User != nil ||
		req.URL.Path != "/api/v1/marketplace/directory" || req.Method != "GET" ||
		req.Header.Get("Accept") != "application/json" || req.Header.Get("Cache-Control") != "no-cache" ||
		len(req.Header) != 2 {
		return nil, errors.New("unexpected market request")
	}
	local := req.Clone(req.Context())
	local.URL.Scheme = "http"
	local.URL.Host = "127.0.0.1:" + strconv.Itoa(l.port)
	return http.DefaultTransport.RoundTrip(local)
}

// Only the test binary can substitute a loopback server for the public site.
func TestMain(m *testing.M) {
	if len(os.Args) == 2 && os.Args[1] == "refresh" {
		port, err := strconv.Atoi(strings.TrimPrefix(filepath.Base(os.Args[0]), "market-"))
		if err != nil || port < 1 || port > 65535 || len(os.Environ()) != 0 {
			os.Exit(2)
		}
		if err := refresh(loopback{port}, os.Stdout); err != nil {
			os.Exit(1)
		}
		return
	}
	os.Exit(m.Run())
}

func TestAccountService(t *testing.T) {
	bin, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.CommandContext(t.Context(), "node", "verify.mjs", bin)
	cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
	if err := cmd.Run(); err != nil {
		t.Fatal(err)
	}
}

func TestPageLimits(t *testing.T) {
	const valid = `{"items":[],"total":0}`
	for _, test := range []struct {
		name  string
		pages int
		bytes int
		ok    bool
	}{
		{"last page", maxPages, 0, true},
		{"too many pages", maxPages + 1, 0, false},
		{"last byte", 2, maxBytes, true},
		{"too many decompressed bytes", 2, maxBytes + 1, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
				page, _ := strconv.Atoi(req.URL.Query().Get("cursor"))
				if page >= maxPages {
					t.Error("fetched beyond the page limit")
				}
				first := fmt.Sprintf(`{"items":[],"total":0,"next":"%d"}`, page+1)
				if page+1 < test.pages {
					fmt.Fprint(w, first)
					return
				}
				w.Header().Set("Content-Encoding", "gzip")
				z := gzip.NewWriter(w)
				defer z.Close()
				fmt.Fprint(z, valid, strings.Repeat(" ", max(0, test.bytes-len(first)-len(valid))))
			}))
			defer srv.Close()
			u, _ := url.Parse(srv.URL)
			port, _ := strconv.Atoi(u.Port())
			var out bytes.Buffer
			err := refresh(loopback{port}, &out)
			if test.ok && (err != nil || out.String() != "[]\n") {
				t.Fatalf("valid empty snapshot: %s, %v", out.String(), err)
			}
			if !test.ok && (err == nil || out.Len() != 0) {
				t.Fatalf("expected failure without output, got %d bytes, %v", out.Len(), err)
			}
		})
	}
}

func TestTimeoutAcrossPages(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		if req.URL.Query().Get("cursor") == "" {
			fmt.Fprint(w, `{"items":[],"next":"slow"}`)
			return
		}
		w.WriteHeader(http.StatusOK)
		w.(http.Flusher).Flush()
		<-req.Context().Done()
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	port, _ := strconv.Atoi(u.Port())
	ctx, cancel := context.WithTimeout(t.Context(), 200*time.Millisecond)
	defer cancel()
	items, err := fetchDirectory(ctx, &http.Client{Transport: loopback{port}})
	if !errors.Is(err, context.DeadlineExceeded) || items != nil {
		t.Fatalf("stalled directory yielded %+v, %v", items, err)
	}
}
