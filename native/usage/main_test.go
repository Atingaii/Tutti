package main

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
)

func TestCompleteLines(t *testing.T) {
	first := strings.Repeat("x", (256<<10)-4) + "\"usage\":123\r\n"
	last := "\nignore\n\"session\"\n"
	input := first + last + "\"usage\""
	const start = 129
	needles := [][]byte{[]byte(`"usage"`), []byte(`"session"`)}
	result, err := scan(strings.NewReader(input), start, start+int64(len(input)), "contains", needles, false)
	if err != nil {
		t.Fatal(err)
	}
	want := start + int64(len(first+last))
	records := []record{
		{start + int64(len(first)), strings.TrimSuffix(first, "\r\n")},
		{want, `"session"`},
	}
	if result.Offset != want || !slices.Equal(result.Records, records) {
		t.Fatal("missing or misaligned record across a buffer boundary")
	}
}

func TestTimeline(t *testing.T) {
	header := func(stamp string) string {
		return `{"timestamp":"2026-01-02T` + stamp + `Z","type":"response_item","payload":`
	}
	ignored := header("01:02:03.123456789") + strings.Repeat("x", maxText+1) + "\n"
	token := `{"timestamp":"2026-01-02T01:02:03.123Z","type":"event_msg","payload":{"type":"token_count"}}`
	input := ignored + token + "\n" + header("01:02:03.123456788") + "null}\n" + header("03:00:00") + "null}"
	result, err := scan(strings.NewReader(input), 0, int64(len(input)), "timeline", nil, false)
	if err != nil {
		t.Fatal(err)
	}
	records := []record{{int64(len(ignored+token) + 1), token}}
	if result.Latest != "2026-01-02T01:02:03.123456789Z" ||
		!slices.Equal(result.Records, records) || result.Offset != int64(strings.LastIndexByte(input, '\n')+1) {
		t.Fatal("timeline lost a count or included an incomplete timestamp")
	}
}

func TestAmbiguousEnvelopes(t *testing.T) {
	input := strings.Join([]string{
		`{"timestamp":"2026-01-02T1:02:03.123Z","type":"response_item","payload":{}}`,
		`{"timestamp":"2026-01-02T01:02:03.123Z","type":"event_msg","payload":{"type":"thread_settings_applied"}}`,
		`{"timestamp":"2026-01-02T01:02:03.123Z","type":"event_msg","payload":{"type":"to\u006ben_count"}}`,
		`{"type":"event_msg","timestamp":"2026-01-02T01:02:03.123Z","payload":{"type":"token_count"}}`,
		`{"timestamp":"2026-01-02T01:02:03.123Z","type":"event_msg","payload":{"type":"` + strings.Repeat("a", 55) + `","type":"token_count"}}`,
	}, "\n") + "\n"
	result, err := scan(strings.NewReader(input), 0, int64(len(input)), "timeline", nil, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Records) != 5 || result.Latest != "" {
		t.Fatal("unrecognized envelope did not reach the reader")
	}
}

func TestRetry(t *testing.T) {
	dense := strings.Repeat(strings.Repeat("x", 63)+"\n", 32768)
	for _, input := range []string{"bad\xff\n", strings.Repeat("a", maxText+1) + "\n", dense} {
		if result, err := scan(strings.NewReader(input), 0, int64(len(input)), "codex", nil, false); err == nil || result != nil {
			t.Fatal("accepted a malformed, oversized or dense selection")
		}
	}
	if result, err := scan(strings.NewReader("short\n"), 0, 20, "codex", nil, false); err == nil || result != nil {
		t.Fatal("short read accepted")
	}
}

func TestLargeNonmatchingRecord(t *testing.T) {
	first := strings.Repeat("x", maxText+1) + "\n"
	match := "\"usage\"\r\n"
	tail := strings.Repeat("x", 64<<20+1)
	input := first + match + tail
	needles := [][]byte{[]byte(`"usage"`)}
	result, err := scan(strings.NewReader(input), 0, int64(len(input)), "contains", needles, false)
	want := []record{{int64(len(first + match)), `"usage"`}}
	if err != nil {
		t.Fatal(err)
	}
	if result.Offset != int64(len(input)) || !slices.Equal(result.Records, want) {
		t.Fatal("large nonmatching records hid usage or prevented the cursor from advancing")
	}
	start := result.Offset
	end := start + int64(2*len(match))
	result, err = scan(strings.NewReader(match+match), start, end, "contains", needles, true)
	if err != nil {
		t.Fatal(err)
	}
	if result.Offset != end || !slices.Equal(result.Records, []record{{end, `"usage"`}}) {
		t.Fatal("the remainder of a discarded record was treated as a new record")
	}
}

func TestLargeCandidateFallback(t *testing.T) {
	// The closing quote arrives in the next chunk, after the scanner has stopped buffering.
	prefix := strings.Repeat("x", maxText+(256<<10)-4)
	needles := [][]byte{[]byte(`"usage"`)}
	for _, fixture := range []struct{ mode, end string }{
		{"contains", `"usage"`},
		{"session", `"us\u0061ge"`},
	} {
		input := prefix + fixture.end + "\n"
		result, err := scan(strings.NewReader(input), 0, int64(len(input)), fixture.mode, needles, false)
		if err != retry || result != nil {
			t.Fatalf("%s lost a candidate whose spelling crosses a chunk boundary", fixture.mode)
		}
	}
}

func BenchmarkSelection(b *testing.B) {
	tool := `{"timestamp":"2026-01-02T01:02:03.123Z","type":"message","message":{"role":"toolResult","text":"` +
		strings.Repeat("synthetic tool response text", 1200) + `"}}`
	usage := `{"type":"message","message":{"usage":{"input":420,"output":4}}}`
	log := strings.Repeat(tool+"\n"+usage+"\n", 256)
	needles := [][]byte{[]byte(`"usage"`), []byte(`"session"`), []byte(`"model_change"`)}
	b.SetBytes(int64(len(log)))
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		r, err := scan(strings.NewReader(log), 0, int64(len(log)), "contains", needles, false)
		if err != nil || len(r.Records) != 256 {
			b.Fatal("incomplete scan")
		}
	}
}

func TestSessionRecords(t *testing.T) {
	terms := [][]byte{[]byte(`"session"`), []byte(`"request/header"`), []byte(`"usage"`)}
	lines := []string{
		`{"type":"session","seedLength":2}`,
		`{"type":"request\/header","data":{"header":{}}}`,
		`{"type":"assistant/attempt","data":{"\u0075sage":{"inputTokens":1}}}`,
		`{"timestamp":"2026-01-02T01:02:03Z","type":"response_item","payload":{},"type":"session"}`,
		`{"type":"assistant/message","data":{"usage":{"inputTokens":2}}}`,
	}
	const start = 123
	input := strings.Repeat(`{"type":"tool","text":"unrelated"}`+"\n", 100) + strings.Join(lines, "\r\n") + "\r\n"
	end := start + int64(len(input))
	result, err := scan(strings.NewReader(input), start, end, "session", terms, false)
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Records) != len(lines) || result.Offset != end {
		t.Fatalf("got %+v", result)
	}
	for i, line := range lines {
		record := result.Records[i]
		if record.Text != line || record.End != start+int64(strings.Index(input, line)+len(line)+2) {
			t.Fatalf("wrong line or offset: %+v", record)
		}
	}
}

func TestPiMessageText(t *testing.T) {
	payload := strings.Repeat(`body\n"escaped"`+" \u6587\u672c ", 16000)
	quoted, err := json.Marshal(payload + "\\")
	if err != nil {
		t.Fatal(err)
	}
	prefix := `{"message":{"content":[{"type":"text","text":`
	suffix := `}],"usage":{"input":7,"output":8,"cost":{"total":0.25}}}}`
	first := prefix + string(quoted) + suffix
	broken := prefix + `"\q` + strings.Repeat("x", 9000) + `"` + suffix
	input := first + "\r\n" + broken + "\n" + first
	result, err := scan(strings.NewReader(input), 0, int64(len(input)), "pi", [][]byte{[]byte(`"usage"`)}, false)
	if err != nil {
		t.Fatal(err)
	}
	want := []record{
		{int64(len(first) + 2), prefix + `""` + suffix},
		{int64(len(first) + len(broken) + 3), broken},
	}
	if !slices.Equal(result.Records, want) || result.Offset != want[1].End {
		t.Fatal("lost usage, changed invalid JSON, or counted an incomplete line")
	}
}
