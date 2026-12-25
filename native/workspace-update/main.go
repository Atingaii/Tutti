package main

import (
	"crypto/ed25519"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"slices"
	"time"
)

const installerLimit = 32 << 10

func main() {
	if os.Geteuid() == 0 {
		os.Exit(1)
	}
	// curl and net/http disagree on proxy precedence, bypass lists and custom CA bundles.
	for _, name := range []string{"http_proxy", "HTTP_PROXY", "https_proxy", "HTTPS_PROXY", "all_proxy", "ALL_PROXY", "CURL_CA_BUNDLE"} {
		if os.Getenv(name) != "" {
			os.Exit(78)
		}
	}
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run(args []string) error {
	switch {
	case len(args) == 3 && args[0] == "release":
		return release(args[1], args[2], os.Stdout)
	case len(args) == 4 && args[0] == "archive":
		return archive(args[1], args[2], args[3])
	default:
		return errors.New("invalid workspace update arguments")
	}
}

func allowedURL(u *url.URL) bool {
	return u.Hostname() != "" && u.User == nil && u.Fragment == "" &&
		(u.Scheme == "https" || u.Scheme == "http" && u.Hostname() == "127.0.0.1")
}

func client(archives bool) *http.Client {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.Proxy = nil
	transport.DialContext = (&net.Dialer{Timeout: 10 * time.Second}).DialContext
	transport.DisableCompression = true
	timeout := 30 * time.Second
	if archives {
		timeout = 180 * time.Second
	}
	return &http.Client{
		Transport: transport,
		Timeout:   timeout,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if !archives || len(via) > 50 || req.URL.Scheme != "https" || !allowedURL(req.URL) {
				return http.ErrUseLastResponse
			}
			req.Header.Del("Referer")
			return nil
		},
	}
}

func fetch(c *http.Client, address string, limit int64) ([]byte, error) {
	res, err := c.Get(address)
	if err != nil {
		return nil, errors.New("workspace release download failed")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("workspace release returned HTTP %d", res.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil || int64(len(body)) > limit {
		return nil, errors.New("invalid workspace release size")
	}
	return body, nil
}

func release(origin, key string, out io.Writer) error {
	u, err := url.Parse(origin)
	if err != nil || !allowedURL(u) || u.Scheme+"://"+u.Host != origin {
		return errors.New("invalid workspace origin")
	}
	der, err := base64.StdEncoding.DecodeString(key)
	if err != nil {
		return errors.New("invalid workspace update key")
	}
	public, err := x509.ParsePKIXPublicKey(der)
	signingKey, ok := public.(ed25519.PublicKey)
	if err != nil || !ok {
		return errors.New("invalid workspace update key")
	}
	c := client(false)
	address := origin + "/workspace/install.sh"
	done := make(chan struct{})
	var signature []byte
	var sigErr error
	go func() {
		signature, sigErr = fetch(c, address+".sig", ed25519.SignatureSize)
		close(done)
	}()
	installer, err := fetch(c, address, installerLimit)
	<-done
	if err != nil {
		return err
	}
	if sigErr != nil {
		return sigErr
	}
	if !ed25519.Verify(signingKey, installer, signature) {
		return errors.New("workspace update signature is invalid")
	}
	_, err = out.Write(append(signature, installer...))
	return err
}

func archive(address, checksum, file string) error {
	u, err := url.Parse(address)
	if err != nil || !allowedURL(u) {
		return errors.New("invalid archive URL")
	}
	expected, err := hex.DecodeString(checksum)
	if err != nil || len(expected) != sha256.Size {
		return errors.New("invalid archive checksum")
	}
	c := client(true)
	for attempt := 0; ; attempt++ {
		retry, err := transfer(c, address, file, [sha256.Size]byte(expected))
		if !retry || attempt != 0 {
			return err
		}
		time.Sleep(time.Second)
	}
}

func transfer(c *http.Client, address, file string, expected [sha256.Size]byte) (bool, error) {
	res, err := c.Get(address)
	if err != nil {
		return os.IsTimeout(err), errors.New("workspace archive download failed")
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		retry := slices.Contains([]int{408, 429, 500, 502, 503, 504}, res.StatusCode)
		return retry, fmt.Errorf("workspace archive returned HTTP %d", res.StatusCode)
	}
	f, err := os.OpenFile(file, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return false, errors.New("could not create workspace archive")
	}
	hash := sha256.New()
	_, err = io.Copy(io.MultiWriter(f, hash), res.Body)
	closed := f.Close()
	if err != nil || closed != nil {
		os.Remove(file)
		return os.IsTimeout(err), errors.New("workspace archive transfer failed")
	}
	if [sha256.Size]byte(hash.Sum(nil)) != expected {
		os.Remove(file)
		return false, errors.New("workspace archive checksum mismatch")
	}
	return false, nil
}
