package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"math/big"
	"net"
	"testing"
	"time"

	"golang.org/x/crypto/acme"
)

func TestPublicIPTLS(t *testing.T) {
	ip := net.ParseIP("203.0.113.10")
	dir := t.TempDir()
	manager := &ipTLS{dir: dir, ip: ip}
	hello := &tls.ClientHelloInfo{SupportedProtos: []string{"http/1.1"}}
	if _, err := manager.selectCert(hello); err == nil {
		t.Fatal("unexpected fallback certificate")
	}
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	now := time.Now()
	leaf := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: now.Add(-time.Minute), NotAfter: now.Add(160 * time.Hour), IPAddresses: []net.IP{ip}, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der, err := x509.CreateCertificate(rand.Reader, leaf, leaf, key.Public(), key)
	if err != nil {
		t.Fatal(err)
	}
	manager.roots = x509.NewCertPool()
	root, _ := x509.ParseCertificate(der)
	manager.roots.AddCert(root)
	if err := manager.install(key, [][]byte{der}); err != nil {
		t.Fatal(err)
	}
	original, err := manager.selectCert(hello)
	if err != nil {
		t.Fatal(err)
	}
	if manager.delay(now) < 80*time.Hour || manager.delay(now) > 110*time.Hour {
		t.Fatal("wrong refresh schedule")
	}
	if manager.delay(now.Add(125*time.Hour)) > 0 {
		t.Fatal("did not request renewal")
	}
	challenge := &tls.ClientHelloInfo{SupportedProtos: []string{acme.ALPNProto}}
	if _, err := manager.selectCert(challenge); err == nil {
		t.Fatal("wrong ALPN accepted")
	}
	pending := &tls.Certificate{}
	manager.challenge.Store(pending)
	if v, _ := manager.selectCert(challenge); v != pending {
		t.Fatal("no active challenge")
	}
	if v, _ := manager.selectCert(hello); v != original {
		t.Fatal("challenge leaked")
	}
	if err := manager.install(key, [][]byte{{0}}); err == nil {
		t.Fatal("accepted invalid certificate")
	}
	if v, _ := manager.selectCert(hello); v != original {
		t.Fatal("lost good chain during a failed renewal")
	}
	loaded := &ipTLS{dir: dir, ip: ip, roots: manager.roots}
	if err := loaded.restore(); err != nil {
		t.Fatal(err)
	}
	loaded.ip = net.ParseIP("203.0.113.11")
	if err := loaded.restore(); err == nil {
		t.Fatal("accepted another IP")
	}
	first, err := manager.accountKey()
	if err != nil {
		t.Fatal(err)
	}
	second, err := manager.accountKey()
	if err != nil || !first.Equal(second) {
		t.Fatal("account key changed")
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := manager.obtain(ctx); !errors.Is(err, context.Canceled) {
		t.Fatalf("bad cancellation: %v", err)
	}
}
