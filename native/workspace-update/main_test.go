package main

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestSignedRelease(t *testing.T) {
	pub, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKIXPublicKey(pub)
	if err != nil {
		t.Fatal(err)
	}
	key := base64.StdEncoding.EncodeToString(der)
	script := []byte("#!/bin/sh\nrevision='7'\n")
	sig := ed25519.Sign(private, script)
	for _, test := range []struct {
		name            string
		body, signature []byte
		ok              bool
	}{
		{"signed", script, sig, true},
		{"modified", append(script, 'x'), sig, false},
		{"short signature", script, sig[:63], false},
		{"long signature", script, append(sig, 'x'), false},
		{"oversized", make([]byte, 32769), ed25519.Sign(private, make([]byte, 32769)), false},
		{"redirect", script, sig, false},
	} {
		t.Run(test.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if test.name == "redirect" && r.URL.Path == "/workspace/install.sh" {
					http.Redirect(w, r, "/other", http.StatusFound)
					return
				}
				switch r.URL.Path {
				case "/workspace/install.sh", "/other":
					w.Write(test.body)
				case "/workspace/install.sh.sig":
					w.Write(test.signature)
				default:
					http.NotFound(w, r)
				}
			}))
			defer server.Close()
			var out bytes.Buffer
			err := release(server.URL, key, &out)
			if test.ok {
				if err != nil || !bytes.Equal(out.Bytes(), append(sig, script...)) {
					t.Fatalf("signed bytes changed or rejected: %v", err)
				}
			} else if err == nil || out.Len() != 0 {
				t.Fatal("returned unverified content")
			}
		})
	}
}

func TestArchive(t *testing.T) {
	body := bytes.Repeat([]byte("workspace"), 8192)
	sum := fmt.Sprintf("%x", sha256.Sum256(body))
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/redirect":
			http.Redirect(w, r, "http://"+r.Host+"/release", http.StatusFound)
			return
		case "/short":
			w.Header().Set("Content-Length", fmt.Sprint(len(body)+1))
		case "/partial":
			w.WriteHeader(http.StatusPartialContent)
		}
		w.Write(body)
	}))
	defer server.Close()
	root := t.TempDir()
	file := filepath.Join(root, "archive")
	for _, test := range []struct{ path, hash string }{
		{"/redirect", sum},
		{"/partial", sum},
		{"/short", sum},
		{"/release", fmt.Sprintf("%064d", 0)},
		{"/release", "invalid"},
	} {
		if err := archive(server.URL+test.path, test.hash, file); err == nil {
			t.Fatalf("accepted %s", test.path)
		}
		if _, err := os.Lstat(file); !os.IsNotExist(err) {
			t.Fatal("retained rejected archive")
		}
	}
	if err := archive(server.URL+"/release", sum, file); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(file)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatalf("bad archive permissions: %v", info)
	}
	link := filepath.Join(root, "link")
	if err := os.Symlink(file, link); err != nil {
		t.Fatal(err)
	}
	for _, target := range []string{file, link} {
		if err := archive(server.URL+"/release", sum, target); err == nil {
			t.Fatal("replaced an existing file")
		}
	}
	got, err := os.ReadFile(file)
	if err != nil || !bytes.Equal(got, body) {
		t.Fatal("archive bytes differ")
	}
}
