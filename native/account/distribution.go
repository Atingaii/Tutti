package main

import (
	"bytes"
	"compress/gzip"
	"encoding/binary"
	"errors"
	"io"
	"os"
	"regexp"
	"strconv"
)

// Zero requests the published revision. A nonzero frame contains only an
// authorized roster or public marketplace projection, never a cookie, grant or request header.
const (
	maxProjection = 2 << 20
	maxInstaller  = 1 << 20
	maxRevision   = 1<<53 - 1
)

var revisionLine = regexp.MustCompile("(?m)^revision='([0-9]+)'\\r?$")

type installer struct {
	path     string
	last     os.FileInfo
	revision []byte
}

func (i *installer) matches(info os.FileInfo) bool {
	return i.last != nil && os.SameFile(i.last, info) && i.last.ModTime().Equal(info.ModTime()) &&
		i.last.Size() == info.Size() && i.last.Mode() == info.Mode()
}

func (i *installer) current() []byte {
	info, err := os.Stat(i.path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > maxInstaller {
		i.last = nil
		return nil
	}
	if i.matches(info) {
		return i.revision
	}
	i.last = nil
	file, err := os.Open(i.path)
	if err != nil {
		return nil
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, maxInstaller+1))
	if err != nil || int64(len(data)) != info.Size() {
		return nil
	}
	after, err := file.Stat()
	if err != nil || !os.SameFile(info, after) || !after.ModTime().Equal(info.ModTime()) || after.Size() != info.Size() {
		return nil
	}
	m := revisionLine.FindSubmatch(data)
	if m == nil {
		return nil
	}
	n, err := strconv.ParseUint(string(m[1]), 10, 64)
	if err != nil || n == 0 || n > maxRevision {
		return nil
	}
	i.last, i.revision = info, strconv.AppendUint(nil, n, 10)
	return i.revision
}

// One request and one reply at a time bound memory independently of traffic.
// A short frame terminates the stream. The caller falls back to its own bytes.
func distribute(path string, in io.Reader, out io.Writer) error {
	release := installer{path: path}
	var header [4]byte
	var compressed bytes.Buffer
	var writer *gzip.Writer
	var buffer []byte
	for {
		_, err := io.ReadFull(in, header[:])
		if err == io.EOF {
			return nil
		}
		if err != nil {
			return err
		}
		size := binary.BigEndian.Uint32(header[:])
		var reply []byte
		switch {
		case size == 0:
			reply = release.current()
		case size > maxProjection:
			return errors.New("account projection too large")
		default:
			if cap(buffer) < int(size) {
				buffer = make([]byte, size)
			}
			payload := buffer[:size]
			if _, err = io.ReadFull(in, payload); err != nil {
				return err
			}
			compressed.Reset()
			if writer == nil {
				writer, err = gzip.NewWriterLevel(&compressed, gzip.BestSpeed)
				if err != nil {
					return err
				}
			} else {
				writer.Reset(&compressed)
			}
			if _, err = writer.Write(payload); err != nil {
				return err
			}
			if err = writer.Close(); err != nil {
				return err
			}
			if compressed.Len() < len(payload) {
				reply = compressed.Bytes()
			}
		}
		binary.BigEndian.PutUint32(header[:], uint32(len(reply)))
		if _, err = out.Write(header[:]); err != nil {
			return err
		}
		if len(reply) > 0 {
			if _, err = out.Write(reply); err != nil {
				return err
			}
		}
	}
}
