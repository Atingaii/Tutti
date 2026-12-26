package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"time"
)

const (
	directoryURL = "https://www.kettu.sh/api/v1/marketplace/directory"
	maxBytes     = 8 << 20
	maxPages     = 64
)

var (
	cursorPattern = regexp.MustCompile(`^[A-Za-z0-9+/=_-]{1,256}$`)
	invalidPage   = errors.New("invalid marketplace page")
)

func main() {
	if len(os.Args) == 3 && os.Args[1] == "distribute" {
		if distribute(os.Args[2], os.Stdin, os.Stdout) != nil {
			os.Exit(1)
		}
		return
	}
	if len(os.Args) != 2 || os.Args[1] != "refresh" {
		os.Exit(2)
	}
	if refresh(http.DefaultTransport, os.Stdout) != nil {
		os.Exit(1)
	}
}

func refresh(transport http.RoundTripper, out io.Writer) error {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	client := &http.Client{
		Transport: transport,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	items, err := fetchDirectory(ctx, client)
	if err != nil {
		return err
	}
	encoder := json.NewEncoder(out)
	encoder.SetEscapeHTML(false)
	return encoder.Encode(items)
}

func readPage(ctx context.Context, client *http.Client, cursor string, remaining int64) ([]byte, error) {
	endpoint := directoryURL
	if cursor != "" {
		endpoint += "?cursor=" + url.QueryEscape(cursor)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Cache-Control", "no-cache")
	res, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return nil, errors.New("marketplace unavailable")
	}
	raw, err := io.ReadAll(io.LimitReader(res.Body, remaining+1))
	if err != nil {
		return nil, err
	}
	if int64(len(raw)) > remaining {
		return nil, errors.New("marketplace response too large")
	}
	return raw, nil
}

func fetchDirectory(ctx context.Context, client *http.Client) ([]listing, error) {
	dir := directory{
		ids:       make(map[string]bool),
		positions: make(map[string]int),
		items:     make([]listing, 0),
	}
	remaining := int64(maxBytes)
	seen := make(map[string]bool)
	cursor := ""
	for {
		raw, err := readPage(ctx, client, cursor, remaining)
		if err != nil {
			return nil, err
		}
		remaining -= int64(len(raw))
		var page fields
		if json.Unmarshal(raw, &page) != nil {
			return nil, invalidPage
		}
		if err := dir.addPage(page); err != nil {
			return nil, err
		}
		if nullish(page["next"]) {
			break
		}
		cursor = text(page["next"])
		if !cursorPattern.MatchString(cursor) || seen[cursor] || len(seen) >= maxPages-1 {
			return nil, errors.New("invalid marketplace cursor")
		}
		seen[cursor] = true
	}
	if (dir.total != nil && *dir.total != int64(len(dir.ids))) || (len(dir.items) == 0 && (dir.total == nil || *dir.total != 0)) {
		return nil, errors.New("incomplete directory")
	}
	return dir.items, nil
}
