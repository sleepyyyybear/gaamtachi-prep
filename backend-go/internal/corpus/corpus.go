// Package corpus parses and chunks standardized Markdown for PubMed and retrieval tests.
// Live corpus synchronization is owned by the Python data pipeline.
//
// File format: a small header between "---" lines, then plain text with blank lines between
// paragraphs.
//
//	---
//	title: Hướng dẫn điều trị dự phòng PrEP
//	version: 2024
//	language: vi
//	source: Bộ Y tế
//	---
//	Paragraph one...
package corpus

import (
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
	"unicode/utf8"
)

type Doc struct {
	ID, Title, Version, Language, Source string
	DocType                              string
	License                              string
	PermissionStatus                     string
	Body                                 string
}

type Piece struct {
	ID    string
	Index int
	Text  string
}

const MaxChunkRunes = 900

// Parse reads one file's content.
func Parse(content string) (Doc, error) {
	var d Doc
	sc := bufio.NewScanner(strings.NewReader(content))
	sc.Buffer(make([]byte, 1<<20), 1<<20)
	if !sc.Scan() || strings.TrimSpace(sc.Text()) != "---" {
		return d, errors.New("file must start with a --- header")
	}
	closed := false
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "---" {
			closed = true
			break
		}
		k, v, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		v = strings.TrimSpace(v)
		switch strings.ToLower(strings.TrimSpace(k)) {
		case "title":
			d.Title = v
		case "version":
			d.Version = v
		case "language":
			d.Language = v
		case "source":
			d.Source = v
		case "doc_type":
			d.DocType = v
		case "license":
			d.License = v
		case "permission_status":
			d.PermissionStatus = v
		}
	}
	if !closed {
		return d, errors.New("header is not closed with ---")
	}
	if strings.EqualFold(strings.Trim(d.License, `"'`), "REVIEW REQUIRED") {
		return d, errors.New("review-required draft cannot be loaded before license and permission approval")
	}
	if d.PermissionStatus != "" && !strings.EqualFold(strings.Trim(d.PermissionStatus, `"'`), "cleared") {
		return d, fmt.Errorf("permission_status %q is not cleared", d.PermissionStatus)
	}
	if d.DocType == "" {
		d.DocType = "guideline"
	}
	switch d.DocType {
	case "guideline", "book", "education", "research":
	default:
		return d, fmt.Errorf("invalid doc_type %q: must be guideline, book, education, or research", d.DocType)
	}
	var body strings.Builder
	for sc.Scan() {
		body.WriteString(sc.Text())
		body.WriteByte('\n')
	}
	d.Body = strings.TrimSpace(body.String())
	if d.Title == "" || d.Body == "" || (d.Language != "en" && d.Language != "vi") {
		return d, errors.New("title, body and language (en or vi) are required")
	}
	d.ID = uuidFrom(d.Title + "|" + d.Version + "|" + d.Language)
	return d, nil
}

// uuidFrom makes a stable, UUID-shaped id from text (version and variant bits set as for v5).
func uuidFrom(s string) string {
	h := sha256.Sum256([]byte(s))
	b := h[:16]
	b[6] = (b[6] & 0x0f) | 0x50
	b[8] = (b[8] & 0x3f) | 0x80
	x := hex.EncodeToString(b)
	return x[0:8] + "-" + x[8:12] + "-" + x[12:16] + "-" + x[16:20] + "-" + x[20:32]
}

// Chunks packs whole paragraphs up to MaxChunkRunes; a paragraph longer than that is cut at
// sentence ends, then at spaces.
func Chunks(doc Doc) []Piece {
	var units []string
	for _, p := range strings.Split(doc.Body, "\n\n") {
		p = strings.Join(strings.Fields(p), " ")
		if p != "" {
			units = append(units, splitLong(p)...)
		}
	}
	var out []Piece
	var cur strings.Builder
	flush := func() {
		if t := strings.TrimSpace(cur.String()); t != "" {
			i := len(out)
			out = append(out, Piece{ID: uuidFrom(fmt.Sprintf("%s#%d", doc.ID, i)), Index: i, Text: t})
		}
		cur.Reset()
	}
	for _, u := range units {
		if cur.Len() > 0 && utf8.RuneCountInString(cur.String())+1+utf8.RuneCountInString(u) > MaxChunkRunes {
			flush()
		}
		if cur.Len() > 0 {
			cur.WriteByte(' ')
		}
		cur.WriteString(u)
	}
	flush()
	return out
}

func splitLong(p string) []string {
	if utf8.RuneCountInString(p) <= MaxChunkRunes {
		return []string{p}
	}
	var parts []string
	var cur strings.Builder
	emit := func() {
		if cur.Len() > 0 {
			parts = append(parts, strings.TrimSpace(cur.String()))
			cur.Reset()
		}
	}
	for _, w := range strings.Fields(p) {
		if utf8.RuneCountInString(cur.String())+1+utf8.RuneCountInString(w) > MaxChunkRunes {
			emit()
		}
		if cur.Len() > 0 {
			cur.WriteByte(' ')
		}
		cur.WriteString(w)
		if strings.HasSuffix(w, ".") || strings.HasSuffix(w, "!") || strings.HasSuffix(w, "?") {
			if utf8.RuneCountInString(cur.String()) > MaxChunkRunes*2/3 {
				emit()
			}
		}
	}
	emit()
	return parts
}
