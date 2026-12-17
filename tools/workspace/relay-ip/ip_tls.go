// Built only in the standalone Kettu relay distribution (AGPL-3.0).
// The workspace speaks ordinary verified TLS even for a literal IP address.
package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"net"
	"os"
	"path/filepath"
	"sync/atomic"
	"time"

	"golang.org/x/crypto/acme"
)

type ipTLS struct {
	dir                string
	ip                 net.IP
	roots              *x509.CertPool
	current, challenge atomic.Pointer[tls.Certificate]
}

func (m *ipTLS) selectCert(hello *tls.ClientHelloInfo) (*tls.Certificate, error) {
	if len(hello.SupportedProtos) == 1 && hello.SupportedProtos[0] == acme.ALPNProto {
		if c := m.challenge.Load(); c != nil {
			return c, nil
		}
		return nil, errors.New("no validation pending")
	}
	if c := m.current.Load(); c != nil && time.Now().Before(c.Leaf.NotAfter) {
		return c, nil
	}
	return nil, errors.New("no valid IP certificate yet")
}

func (m *ipTLS) save(name string, data []byte) error {
	f, err := os.CreateTemp(m.dir, ".issue-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), filepath.Join(m.dir, name))
}

func newKey() (*ecdsa.PrivateKey, error) { return ecdsa.GenerateKey(elliptic.P256(), rand.Reader) }

func (m *ipTLS) accountKey() (*ecdsa.PrivateKey, error) {
	b, err := os.ReadFile(filepath.Join(m.dir, "issuer.key"))
	if err == nil {
		return x509.ParseECPrivateKey(b)
	}
	if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	key, err := newKey()
	if err != nil {
		return nil, err
	}
	b, err = x509.MarshalECPrivateKey(key)
	if err != nil {
		return nil, err
	}
	return key, m.save("issuer.key", b)
}

func (m *ipTLS) validated(data []byte) (*tls.Certificate, error) {
	pair, err := tls.X509KeyPair(data, data)
	if err != nil {
		return nil, err
	}
	leaf, err := x509.ParseCertificate(pair.Certificate[0])
	if err != nil {
		return nil, err
	}
	intermediate := x509.NewCertPool()
	for _, der := range pair.Certificate[1:] {
		c, err := x509.ParseCertificate(der)
		if err != nil {
			return nil, err
		}
		intermediate.AddCert(c)
	}
	if _, err := leaf.Verify(x509.VerifyOptions{DNSName: m.ip.String(), Roots: m.roots, Intermediates: intermediate}); err != nil {
		return nil, err
	}
	pair.Leaf = leaf
	return &pair, nil
}

func (m *ipTLS) restore() error {
	data, err := os.ReadFile(filepath.Join(m.dir, "public-ip.pem"))
	if err != nil {
		return err
	}
	c, err := m.validated(data)
	if err == nil {
		m.current.Store(c)
	}
	return err
}

func (m *ipTLS) install(key *ecdsa.PrivateKey, chain [][]byte) error {
	der, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		return err
	}
	data := pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der})
	for _, b := range chain {
		data = append(data, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: b})...)
	}
	c, err := m.validated(data)
	if err != nil {
		return err
	}
	if err = m.save("public-ip.pem", data); err != nil {
		return err
	}
	m.current.Store(c)
	return nil
}

func (m *ipTLS) obtain(ctx context.Context) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	key, err := m.accountKey()
	if err != nil {
		return err
	}
	client := &acme.Client{Key: key, DirectoryURL: acme.LetsEncryptURL}
	_, err = client.Register(ctx, &acme.Account{}, acme.AcceptTOS)
	if err != nil && !errors.Is(err, acme.ErrAccountAlreadyExists) {
		return err
	}
	order, err := client.AuthorizeOrder(ctx, acme.IPIDs(m.ip.String()), acme.WithOrderIssuanceProfile("shortlived"))
	if err != nil {
		return err
	}
	for _, uri := range order.AuthzURLs {
		auth, err := client.GetAuthorization(ctx, uri)
		if err != nil {
			return err
		}
		if auth.Identifier.Type != "ip" || !net.ParseIP(auth.Identifier.Value).Equal(m.ip) {
			return errors.New("unexpected validation address")
		}
		if auth.Status == acme.StatusValid {
			continue
		}
		var alpn *acme.Challenge
		for _, c := range auth.Challenges {
			if c.Type == "tls-alpn-01" {
				alpn = c
				break
			}
		}
		if alpn == nil {
			return errors.New("issuer did not offer TLS-ALPN-01")
		}
		cert, err := client.TLSALPN01ChallengeCert(alpn.Token, m.ip.String())
		if err != nil {
			return err
		}
		m.challenge.Store(&cert)
		defer m.challenge.Store(nil)
		if _, err = client.Accept(ctx, alpn); err != nil {
			return err
		}
		if _, err = client.WaitAuthorization(ctx, uri); err != nil {
			return err
		}
		m.challenge.Store(nil)
	}
	order, err = client.WaitOrder(ctx, order.URI)
	if err != nil {
		return err
	}
	leafKey, err := newKey()
	if err != nil {
		return err
	}
	csr, err := x509.CreateCertificateRequest(rand.Reader, &x509.CertificateRequest{IPAddresses: []net.IP{m.ip}}, leafKey)
	if err != nil {
		return err
	}
	chain, _, err := client.CreateOrderCert(ctx, order.FinalizeURL, csr, true)
	if err != nil {
		return err
	}
	return m.install(leafKey, chain)
}

// Renew with one third of the original lifetime left. Existing sockets keep
// running during validation and a failed renewal never replaces the live key.
func (m *ipTLS) delay(now time.Time) time.Duration {
	c := m.current.Load()
	if c == nil {
		return 0
	}
	end := c.Leaf.NotAfter
	return end.Add(-end.Sub(c.Leaf.NotBefore) / 3).Sub(now)
}

func (m *ipTLS) maintain(ctx context.Context, logf func(string, ...any)) {
	if err := m.restore(); err != nil && !errors.Is(err, os.ErrNotExist) {
		logf("cached public IP certificate unavailable: %v", err)
	}
	retry := 2 * time.Minute
	for {
		delay := m.delay(time.Now())
		if delay <= 0 {
			attempt, cancel := context.WithTimeout(ctx, 3*time.Minute)
			err := m.obtain(attempt)
			cancel()
			if err != nil {
				logf("public IP certificate request failed: %v; retrying in %s", err, retry)
				delay = retry
				retry = min(2*retry, time.Hour)
			} else {
				logf("public IP certificate valid until %s", m.current.Load().Leaf.NotAfter.UTC())
				retry = 2 * time.Minute
				delay = max(time.Hour, m.delay(time.Now()))
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(min(delay, time.Hour)):
		}
	}
}

func publicIPTLS(ctx context.Context, dir string, ip net.IP, logf func(string, ...any)) *tls.Config {
	m := &ipTLS{dir: filepath.Join(dir, "acme"), ip: ip}
	go m.maintain(ctx, logf)
	return &tls.Config{GetCertificate: m.selectCert, NextProtos: []string{"http/1.1", acme.ALPNProto}, MinVersion: tls.VersionTLS12}
}
