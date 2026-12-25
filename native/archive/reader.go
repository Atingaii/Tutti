// Experimental reader for the archive comparison. The host passes an already-open file on stdin.
package main

import (
	"crypto/sha256"
	"errors"
	"hash/crc32"
	"io"
	"os"
	"strconv"
)

func run() error {
	info, err := os.Stdin.Stat()
	if err != nil || !info.Mode().IsRegular() || len(os.Args) != 5 {
		return errors.New("invalid source")
	}
	chunk, err := strconv.Atoi(os.Args[2])
	if err != nil || chunk <= 0 || chunk > 1<<20 {
		return errors.New("invalid buffer size")
	}
	offset, err := strconv.ParseInt(os.Args[3], 10, 64)
	if err != nil || offset < 0 {
		return errors.New("invalid offset")
	}
	length, err := strconv.ParseInt(os.Args[4], 10, 64)
	if err != nil || length < -1 {
		return errors.New("invalid length")
	}
	var input io.Reader = os.Stdin
	if length >= 0 {
		input = io.NewSectionReader(os.Stdin, offset, length)
	}
	buf := make([]byte, chunk)
	switch os.Args[1] {
	case "sha":
		hash := sha256.New()
		if _, err := io.CopyBuffer(hash, io.LimitReader(input, 1<<63-1), buf); err != nil {
			return err
		}
		_, err = os.Stdout.Write(hash.Sum(nil))
		return err
	case "zip":
		hash := crc32.NewIEEE()
		if _, err := io.CopyBuffer(io.MultiWriter(hash, os.Stdout), io.LimitReader(input, 1<<63-1), buf); err != nil {
			return err
		}
		_, err = os.NewFile(3, "crc").Write(hash.Sum(nil))
		return err
	case "raw":
		_, err = io.CopyBuffer(os.Stdout, input, buf)
		return err
	default:
		return errors.New("invalid operation")
	}
}

func main() {
	if run() != nil {
		os.Exit(1)
	}
}
