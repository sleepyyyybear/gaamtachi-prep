// Package corpus keeps the legacy Go parser, chunker, and in-memory loader used by seed-check.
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
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path"
	"strings"
	"unicode/utf8"
)

type Doc struct {
	ID, Title, Version, Language, Source, Checksum string
	DocType                                        string
	License                                        string
	PermissionStatus                               string
	Body                                           string
}

// Chunk is one stored passage with its vector. ID must be a UUID.
type Chunk struct {
	ID, DocumentID, Title, Version, Language, DocType, Text string
	Dense                                                   []float32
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
	sum := sha256.Sum256([]byte(content))
	d.Checksum = hex.EncodeToString(sum[:])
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

// ---- loading ---------------------------------------------------------------------------

type Catalog interface {
	// Checksum returns the stored checksum of a document, ok=false when it is new.
	Checksum(ctx context.Context, docID string) (sum string, ok bool, err error)
	Save(ctx context.Context, d Doc, pieces []Piece) error
}

type Embedder interface {
	EmbedPassages(ctx context.Context, texts []string) ([][]float32, error)
}

type Index interface {
	Upsert(ctx context.Context, chunks []Chunk) error
	DeleteDocument(ctx context.Context, documentID string) error
}

type Loader struct {
	Catalog      Catalog
	Embed        Embedder
	Index        Index
	Batch        int // passages per embedding request; default 16
	ForceReembed bool
	Logf         func(format string, args ...any)
}

// Named is a parsed document with the file name it came from (for messages only).
type Named struct {
	Name string
	Doc  Doc
}

// ParseFS parses every *.md and *.txt file directly inside dir of fsys, in name order. It is
// how the documents compiled into the program (package seed) are read.
func ParseFS(fsys fs.FS, dir string) ([]Named, error) {
	entries, err := fs.ReadDir(fsys, dir)
	if err != nil {
		return nil, err
	}
	var out []Named
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		if ext := strings.ToLower(path.Ext(e.Name())); ext != ".md" && ext != ".txt" {
			continue
		}
		raw, err := fs.ReadFile(fsys, path.Join(dir, e.Name()))
		if err != nil {
			return nil, err
		}
		doc, err := Parse(string(raw))
		if err != nil {
			return nil, fmt.Errorf("%s: %w", e.Name(), err)
		}
		out = append(out, Named{Name: e.Name(), Doc: doc})
	}
	return out, nil
}

// Run loads every *.md and *.txt file in dir. Unchanged files (same checksum) are skipped.
// Returns how many documents were loaded.
func (l *Loader) Run(ctx context.Context, dir string) (int, error) {
	docs, err := ParseFS(os.DirFS(dir), ".")
	if err != nil {
		return 0, err
	}
	return l.RunDocs(ctx, docs)
}

// RunDocs loads already-parsed documents the same way Run does.
func (l *Loader) RunDocs(ctx context.Context, docs []Named) (int, error) {
	batch := l.Batch
	if batch == 0 {
		batch = 16
	}
	logf := l.Logf
	if logf == nil {
		logf = func(string, ...any) {}
	}
	loaded := 0
	for _, nd := range docs {
		doc, name := nd.Doc, nd.Name
		if sum, ok, err := l.Catalog.Checksum(ctx, doc.ID); err != nil {
			return loaded, err
		} else if ok && sum == doc.Checksum && !l.ForceReembed {
			logf("unchanged: %s", name)
			continue
		}
		pieces := Chunks(doc)
		chunks := make([]Chunk, 0, len(pieces))
		for i := 0; i < len(pieces); i += batch {
			end := min(i+batch, len(pieces))
			texts := make([]string, 0, end-i)
			for _, p := range pieces[i:end] {
				texts = append(texts, doc.Title+"\n"+p.Text)
			}
			vecs, err := l.Embed.EmbedPassages(ctx, texts)
			if err != nil {
				return loaded, fmt.Errorf("%s: embedding: %w", name, err)
			}
			for j, p := range pieces[i:end] {
				chunks = append(chunks, Chunk{
					ID: p.ID, DocumentID: doc.ID, Title: doc.Title, Version: doc.Version,
					Language: doc.Language, DocType: doc.DocType, Text: p.Text, Dense: vecs[j],
				})
			}
		}
		// Replace the old copy: delete first so a shorter new version leaves no stale passages.
		if err := l.Index.DeleteDocument(ctx, doc.ID); err != nil {
			return loaded, err
		}
		if err := l.Index.Upsert(ctx, chunks); err != nil {
			return loaded, err
		}
		if err := l.Catalog.Save(ctx, doc, pieces); err != nil {
			return loaded, err
		}
		logf("loaded: %s (%d passages)", name, len(pieces))
		loaded++
	}
	return loaded, nil
}
