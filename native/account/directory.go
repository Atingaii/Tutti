package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"errors"
	"math"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

type fields map[string]json.RawMessage

type directory struct {
	total     *int64
	ids       map[string]bool
	positions map[string]int
	items     []listing
}

type listing struct {
	AvatarPack  json.RawMessage    `json:"avatarPack,omitempty"`
	Slug        json.RawMessage    `json:"slug"`
	Category    json.RawMessage    `json:"category"`
	Tags        *[]json.RawMessage `json:"tags,omitempty"`
	Modes       *[]string          `json:"modes,omitempty"`
	Installs    *int64             `json:"installs"`
	UpdatedAt   json.RawMessage    `json:"updatedAt"`
	Locales     json.RawMessage    `json:"locales,omitempty"`
	ID          string             `json:"id"`
	Name        json.RawMessage    `json:"name"`
	Description json.RawMessage    `json:"description"`
	Kind        string             `json:"kind"`
	Version     json.RawMessage    `json:"version"`
	Official    bool               `json:"official"`
	Handle      json.RawMessage    `json:"handle"`
	Visibility  string             `json:"visibility"`
}

type locale struct {
	Title       json.RawMessage `json:"title,omitempty"`
	Description json.RawMessage `json:"description,omitempty"`
}

var (
	idPattern     = regexp.MustCompile(`^[a-zA-Z0-9_-]{1,80}$`)
	localePattern = regexp.MustCompile(`^[a-zA-Z]{2,3}(-[a-zA-Z0-9]{2,8})*$`)
	emptyString   = json.RawMessage(`""`)
)

func nullish(raw json.RawMessage) bool {
	return len(raw) == 0 || raw[0] == 'n'
}

func text(raw json.RawMessage) string {
	if len(raw) < 2 || raw[0] != '"' {
		return ""
	}
	if !bytes.ContainsRune(raw, '\\') && utf8.Valid(raw) {
		return string(raw[1 : len(raw)-1])
	}
	var s string
	json.Unmarshal(raw, &s)
	return s
}

// Go collapses lone surrogates to U+FFFD. JS counts them as distinct IDs even
// on private entries. Prefix these UTF-16 keys with a byte absent from valid UTF-8.
func idKey(id string, raw json.RawMessage) string {
	if !strings.ContainsRune(id, utf8.RuneError) {
		return id
	}
	key := []byte{0xff}
	for i := 1; i < len(raw)-1; {
		r, n := utf8.DecodeRune(raw[i:])
		if r == '\\' {
			if raw[i+1] == 'u' {
				unit, _ := strconv.ParseUint(string(raw[i+2:i+6]), 16, 16)
				r, n = rune(unit), 6
			} else {
				escaped := text(json.RawMessage{'"', '\\', raw[i+1], '"'})
				r, n = rune(escaped[0]), 2
			}
		}
		if r > 0xffff {
			high, low := utf16.EncodeRune(r)
			key = binary.BigEndian.AppendUint16(key, uint16(high))
			r = low
		}
		key = binary.BigEndian.AppendUint16(key, uint16(r))
		i += n
	}
	return string(key)
}

func count(raw json.RawMessage) *int64 {
	if len(raw) == 0 || (raw[0] != '-' && (raw[0] < '0' || raw[0] > '9')) {
		return nil
	}
	n, err := strconv.ParseFloat(string(raw), 64)
	if err != nil || n < 0 || n > 1<<53-1 || math.Trunc(n) != n {
		return nil
	}
	i := int64(n)
	return &i
}

// JS slices strings by UTF-16 code unit. Preserve even an escaped or split surrogate.
func clipped(raw json.RawMessage, limit int, fallback json.RawMessage) json.RawMessage {
	if len(raw) < 2 || raw[0] != '"' {
		return fallback
	}
	if len(raw) <= limit+2 {
		return raw
	}
	for i := 1; i < len(raw)-1; limit-- {
		if limit == 0 {
			return append(bytes.Clone(raw[:i]), '"')
		}
		if raw[i] == '\\' {
			if raw[i+1] == 'u' {
				i += 6
			} else {
				i += 2
			}
			continue
		}
		r, n := utf8.DecodeRune(raw[i:])
		if r > 0xffff {
			if limit == 1 {
				high, _ := utf16.EncodeRune(r)
				b := append(bytes.Clone(raw[:i]), '\\', 'u')
				return append(strconv.AppendInt(b, int64(high), 16), '"')
			}
			limit--
		}
		i += n
	}
	return raw
}

func (dir *directory) addPage(page fields) error {
	if raw := page["total"]; !nullish(raw) {
		n := count(raw)
		if n == nil || (dir.total != nil && *dir.total != *n) {
			return errors.New("inconsistent directory total")
		}
		dir.total = n
	}
	raw := page["items"]
	if len(raw) == 0 || raw[0] != '[' {
		return invalidPage
	}
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.Token()
	for decoder.More() {
		var item fields
		if err := decoder.Decode(&item); err != nil {
			var nonObject *json.UnmarshalTypeError
			if errors.As(err, &nonObject) {
				continue
			}
			return err
		}
		if err := dir.add(item); err != nil {
			return err
		}
	}
	return nil
}

func (dir *directory) add(item fields) error {
	id := text(item["id"])
	if raw := item["id"]; len(raw) > 0 && raw[0] == '"' {
		dir.ids[idKey(id, raw)] = true
	}
	official := string(item["official"])
	if text(item["visibility"]) != "public" || (official != "true" && official != "false") {
		return nil
	}
	kind := text(item["kind"])
	switch kind {
	case "mcp-server":
		kind = "mcp"
	case "skill", "mcp", "workflow", "agent-plugin", "theme", "agent", "avatar-pack", "card":
	default:
		return nil
	}
	name := clipped(item["name"], 100, nil)
	description := clipped(item["description"], 480, nil)
	if !idPattern.MatchString(id) || name == nil || description == nil {
		return errors.New("invalid public listing")
	}
	row := listing{
		Slug:        clipped(item["slug"], 100, emptyString),
		Category:    clipped(item["category"], 50, nil),
		Tags:        tags(item["tags"]),
		Installs:    count(item["installs"]),
		UpdatedAt:   clipped(item["updatedAt"], 40, emptyString),
		Locales:     locales(item["locales"]),
		ID:          id,
		Name:        name,
		Description: description,
		Kind:        kind,
		Version:     clipped(item["version"], 32, emptyString),
		Official:    official == "true",
		Handle:      clipped(item["handle"], 80, emptyString),
		Visibility:  "public",
	}
	if kind == "theme" {
		row.Modes = modes(item["theme"])
	}
	// Both directory readers pass small public descriptors to the account
	// service. It checks every asset path before exposing or fetching it.
	if raw := item["avatarPack"]; kind == "avatar-pack" && len(raw) > 0 && len(raw) <= 32*1024 && raw[0] == '{' {
		row.AvatarPack = raw
	}
	if i, ok := dir.positions[id]; ok {
		dir.items[i] = row
	} else {
		dir.positions[id] = len(dir.items)
		dir.items = append(dir.items, row)
	}
	return nil
}

func tags(raw json.RawMessage) *[]json.RawMessage {
	if len(raw) == 0 || raw[0] != '[' {
		return nil
	}
	result := []json.RawMessage{}
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.Token()
	for decoder.More() && len(result) < 20 {
		var tag json.RawMessage
		decoder.Decode(&tag)
		if bytes.Equal(clipped(tag, 64, nil), tag) {
			result = append(result, tag)
		}
	}
	return &result
}

func modes(raw json.RawMessage) *[]string {
	var theme fields
	if json.Unmarshal(raw, &theme) != nil {
		return nil
	}
	raw = theme["modes"]
	if len(raw) == 0 || raw[0] != '[' {
		return nil
	}
	light, dark := false, false
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.Token()
	for decoder.More() && !(light && dark) {
		var mode json.RawMessage
		decoder.Decode(&mode)
		switch text(mode) {
		case "light":
			light = true
		case "dark":
			dark = true
		}
	}
	result := []string{}
	if light {
		result = append(result, "light")
	}
	if dark {
		result = append(result, "dark")
	}
	return &result
}

func locales(raw json.RawMessage) json.RawMessage {
	if len(raw) == 0 || raw[0] != '{' {
		return nil
	}
	const maxLocales = 25
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.Token()
	// Object.entries puts array indices before other keys, including invalid languages.
	indexes := make(map[string]bool)
	names := []string{}
	values := make(map[string]json.RawMessage)
	for decoder.More() {
		key, _ := decoder.Token()
		name := key.(string)
		var entry json.RawMessage
		decoder.Decode(&entry)
		if n, err := strconv.ParseUint(name, 10, 32); err == nil && n < 1<<32-1 && strconv.FormatUint(n, 10) == name {
			indexes[name] = true
			if len(indexes) >= maxLocales {
				return nil
			}
			continue
		}
		if _, ok := values[name]; !ok {
			if len(names) >= maxLocales {
				continue
			}
			names = append(names, name)
		}
		values[name] = entry
	}
	var result bytes.Buffer
	result.WriteByte('{')
	encoder := json.NewEncoder(&result)
	encoder.SetEscapeHTML(false)
	for _, name := range names[:min(len(names), maxLocales-len(indexes))] {
		entry := values[name]
		if !localePattern.MatchString(name) || (entry[0] != '{' && entry[0] != '[') {
			continue
		}
		var translated fields
		if entry[0] == '{' {
			json.Unmarshal(entry, &translated)
		}
		title := clipped(translated["title"], 100, nil)
		if title == nil {
			title = clipped(translated["name"], 100, nil)
		}
		if result.Len() > 1 {
			result.WriteByte(',')
		}
		result.WriteString(strconv.Quote(name))
		result.WriteByte(':')
		encoder.Encode(locale{Title: title, Description: clipped(translated["description"], 480, nil)})
	}
	if result.Len() == 1 {
		return nil
	}
	result.WriteByte('}')
	return result.Bytes()
}
