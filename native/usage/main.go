package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"os"
	"strconv"
	"time"
	"unicode/utf8"
)

const (
	maxText     = 8 << 20
	maxRecords  = 65536
	sampleBytes = 1 << 20
)

type record struct {
	End  int64  `json:"end"`
	Text string `json:"text"`
}

type selection struct {
	Offset  int64    `json:"offset"`
	Records []record `json:"records"`
	Latest  string   `json:"latest,omitempty"`
}

var retry = errors.New("retry in worker")

func main() {
	// The worker owns the only writer. Its termination must stop even a scan with no matches.
	go func() {
		_, _ = io.Copy(io.Discard, os.Stdin)
		os.Exit(1)
	}()
	if run() != nil {
		os.Exit(1)
	}
}

func run() error {
	if len(os.Args) < 4 {
		return retry
	}
	start, e1 := strconv.ParseInt(os.Args[1], 10, 64)
	end, e2 := strconv.ParseInt(os.Args[2], 10, 64)
	mode := os.Args[3]
	if e1 != nil || e2 != nil || start < 0 || end < start {
		return retry
	}
	file := os.NewFile(3, "usage")
	if file == nil {
		return retry
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < end {
		return retry
	}
	var needles [][]byte
	for _, arg := range os.Args[4:] {
		if len(arg) == 0 || arg[len(arg)-1] != '"' || (mode == "session" && (len(arg) < 3 || arg[0] != '"')) {
			return retry
		}
		needles = append(needles, []byte(arg))
	}
	switch mode {
	case "timeline":
	case "session", "contains", "codex", "pi":
		if len(needles) == 0 {
			return retry
		}
	default:
		return retry
	}
	result, err := scan(io.NewSectionReader(file, start, end-start), start, end, mode, needles)
	if err != nil {
		return err
	}
	out := json.NewEncoder(os.Stdout)
	out.SetEscapeHTML(false)
	return out.Encode(result)
}

// Only the canonical envelope lets us ignore a payload without decoding it. Pass all
// other layouts to the original reader, including escaped types and unusual dates.
func skippedTime(line []byte) (time.Time, bool) {
	tail, ok := bytes.CutPrefix(line, []byte(`{"timestamp":"`))
	if !ok {
		return time.Time{}, false
	}
	stamp, tail, ok := bytes.Cut(tail, []byte(`"`))
	if !ok || len(stamp) < 20 || len(stamp) > 30 || stamp[len(stamp)-1] != 'Z' {
		return time.Time{}, false
	}
	if stamp[13] != ':' || stamp[16] != ':' || (stamp[19] != '.' && stamp[19] != 'Z') {
		return time.Time{}, false
	}
	if !bytes.HasPrefix(tail, []byte(`,"type":"response_item","payload":`)) {
		payload, ok := bytes.CutPrefix(tail, []byte(`,"type":"event_msg","payload":{"type":"`))
		if !ok {
			return time.Time{}, false
		}
		event, _, ok := bytes.Cut(payload, []byte(`"`))
		if !ok || len(event) == 0 || len(event)+len(`{"type":""`) > 64 || bytes.Contains(event, []byte(`\`)) {
			return time.Time{}, false
		}
		switch string(event) {
		case "token_count", "thread_settings_applied":
			return time.Time{}, false
		}
	}
	at, err := time.Parse(time.RFC3339Nano, string(stamp))
	return at, err == nil
}

// Every literal ends in a quote. Search each payload once, even for several fields.
func containsAny(line []byte, needles [][]byte) bool {
	for start := 0; start < len(line); {
		next := bytes.IndexByte(line[start:], '"')
		if next < 0 {
			return false
		}
		start += next + 1
		for _, needle := range needles {
			if bytes.HasSuffix(line[:start], needle) {
				return true
			}
		}
	}
	return false
}

// Every relevant key or value is an entire JSON string. Its spelling can
// contain Unicode escapes or an escaped slash, but never an embedded quote.
func sessionCandidate(line []byte, needles [][]byte) bool {
	start := bytes.IndexByte(line, '"')
	for start >= 0 {
		next := bytes.IndexByte(line[start+1:], '"')
		if next < 0 {
			break
		}
		end := start + 1 + next
		if line[end-1] != '\\' && (start == 0 || line[start-1] != '\\') {
			token := line[start : end+1]
			// One ASCII character can occupy up to six bytes as a Unicode escape.
			for _, needle := range needles {
				if bytes.Equal(token, needle) ||
					(next <= (len(needle)-2)*6 && bytes.IndexByte(token, '\\') >= 0) {
					return true
				}
			}
		}
		start = end
	}
	return false
}

// Pi usage never reads text fields. Only replace a complete, valid JSON
// string so a broken message cannot become a billable request.
func piMetadata(line []byte) []byte {
	const minText = 8 << 10
	if len(line) < minText {
		return line
	}
	key := []byte(`"text":"`)
	start := bytes.Index(line, key)
	if start < 1 || (line[start-1] != ',' && line[start-1] != '{') {
		return line
	}
	start += len(key)
	for pos := start; pos < len(line); {
		next := bytes.IndexByte(line[pos:], '"')
		if next < 0 {
			break
		}
		end := pos + next
		back := end
		for back > start && line[back-1] == '\\' {
			back--
		}
		if (end-back)%2 == 0 {
			if end-start >= minText && json.Valid(line[start-1:end+1]) {
				return append(line[:start], line[end:]...)
			}
			break
		}
		pos = end + 1
	}
	return line
}

func scan(input io.Reader, start, end int64, mode string, needles [][]byte) (*selection, error) {
	result := &selection{Offset: start, Records: []record{}}
	reader := bufio.NewReaderSize(input, 256<<10)
	var latest time.Time
	var textBytes int
	minRatio := int64(8)
	if mode == "session" {
		minRatio = 32
	}
	pos := start
	for {
		line, err := reader.ReadSlice('\n')
		pos += int64(len(line))
		var at time.Time
		var skip bool
		if mode == "codex" || mode == "timeline" {
			at, skip = skippedTime(line)
		}
		if err == bufio.ErrBufferFull {
			var parts []byte
			for err == bufio.ErrBufferFull {
				if !skip {
					if len(parts)+len(line) > maxText {
						return nil, retry
					}
					parts = append(parts, line...)
				}
				line, err = reader.ReadSlice('\n')
				pos += int64(len(line))
			}
			if !skip {
				line = append(parts, line...)
			}
		}
		if err == io.EOF {
			if pos != end {
				return nil, retry
			}
			return result, nil
		}
		if err != nil {
			return nil, err
		}
		result.Offset = pos
		if skip {
			if mode == "timeline" && (result.Latest == "" || at.After(latest)) {
				latest = at
				result.Latest = at.Format(time.RFC3339Nano)
			}
			continue
		}
		line = line[:len(line)-1]
		if len(line) == 0 {
			continue
		}
		if mode == "session" {
			if !sessionCandidate(line, needles) {
				continue
			}
		} else if len(needles) > 0 && !containsAny(line, needles) {
			continue
		}
		if len(line) > maxText || len(result.Records) >= maxRecords || !utf8.Valid(line) {
			return nil, retry
		}
		if mode == "pi" {
			line = piMetadata(line)
		}
		textBytes += len(line)
		// Copying dense records through the pipe costs more than decoding them in place.
		read := pos - start
		if textBytes > maxText || (read >= sampleBytes && int64(textBytes)*minRatio > read) {
			return nil, retry
		}
		result.Records = append(result.Records, record{pos, string(bytes.TrimSuffix(line, []byte{'\r'}))})
	}
}
