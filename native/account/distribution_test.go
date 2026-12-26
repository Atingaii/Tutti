package main

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func TestInstallerChangeAndRemoval(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "install.sh")
	current := installer{path: path}
	publish := func(body, want string) {
		t.Helper()
		next := filepath.Join(dir, "next")
		if err := os.WriteFile(next, []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
		if err := os.Rename(next, path); err != nil {
			t.Fatal(err)
		}
		for range 2 {
			got := string(current.current())
			if got != want {
				t.Fatalf("revision = %q, want %q", got, want)
			}
		}
	}
	publish("#!/bin/sh\nrevision='110'\n", "110")
	publish("#!/bin/sh\nrevision='111'\n", "111")
	publish("revision='0000112'\r\n", "112")
	publish("revision='9007199254740992'\n", "")
	publish("revision='0'\n", "")
	publish("prefix_revision='112'\n", "")
	publish("revision='113'\n"+string(make([]byte, maxInstaller)), "")
	publish("revision='114'", "114")
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if len(current.current()) > 0 {
		t.Fatal("retained a removed installer")
	}
}

func TestFramedDistribution(t *testing.T) {
	path := filepath.Join(t.TempDir(), "install.sh")
	if err := os.WriteFile(path, []byte("revision='100'\n"), 0600); err != nil {
		t.Fatal(err)
	}
	var in, out bytes.Buffer
	bodies := [][]byte{bytes.Repeat([]byte("one"), 2000), bytes.Repeat([]byte("0501"), maxProjection/4), bytes.Repeat([]byte("two"), 500)}
	for _, body := range bodies {
		in.Write([]byte{0, 0, 0, 0})
		in.Write(binary.BigEndian.AppendUint32(nil, uint32(len(body))))
		in.Write(body)
	}
	if err := distribute(path, &in, &out); err != nil {
		t.Fatal(err)
	}
	read := func() []byte {
		t.Helper()
		if out.Len() < 4 {
			t.Fatal("missing frame")
		}
		n := int(binary.BigEndian.Uint32(out.Next(4)))
		if n > out.Len() {
			t.Fatal("short frame")
		}
		return out.Next(n)
	}
	for _, body := range bodies {
		if string(read()) != "100" {
			t.Fatal("missing revision")
		}
		reader, err := gzip.NewReader(bytes.NewReader(read()))
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(reader)
		if err != nil || !bytes.Equal(data, body) {
			t.Fatal("projection changed")
		}
		if err = reader.Close(); err != nil {
			t.Fatal(err)
		}
	}
	if out.Len() != 0 {
		t.Fatal("unsolicited reply")
	}
}

func TestRejectInvalidFrames(t *testing.T) {
	for _, input := range [][]byte{{1, 2}, {0, 0, 0, 3, 1}, binary.BigEndian.AppendUint32(nil, maxProjection+1)} {
		var out bytes.Buffer
		if err := distribute("", bytes.NewReader(input), &out); err == nil || out.Len() != 0 {
			t.Fatal("invalid frame produced a reply")
		}
	}
}
