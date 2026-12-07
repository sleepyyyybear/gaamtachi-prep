package corpus

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"
)

const sample = `---
title: Hướng dẫn PrEP
version: 2024
language: vi
source: Bộ Y tế
---
Đoạn một nói về cách uống thuốc mỗi ngày.

Đoạn hai nói về tác dụng phụ thường gặp.
`

func TestParse(t *testing.T) {
	d, err := Parse(sample)
	if err != nil || d.Title != "Hướng dẫn PrEP" || d.Version != "2024" || d.Language != "vi" || d.ID == "" || d.Checksum == "" {
		t.Fatalf("%+v %v", d, err)
	}
	if d.DocType != "guideline" {
		t.Errorf("default DocType: got %q want %q", d.DocType, "guideline")
	}
	for _, dt := range []string{"guideline", "book", "education", "research"} {
		doc, err := Parse("---\ntitle: T\nlanguage: en\ndoc_type: " + dt + "\nlicense: MIT\npermission_status: cleared\n---\nBody text here.")
		if err != nil || doc.DocType != dt || doc.License != "MIT" || doc.PermissionStatus != "cleared" {
			t.Errorf("doc_type %s failed: %+v %v", dt, doc, err)
		}
	}
	for name, bad := range map[string]string{
		"no header":    "chỉ có chữ",
		"unclosed":     "---\ntitle: a\n",
		"no lang":      "---\ntitle: a\n---\nbody",
		"bad lang":     "---\ntitle: a\nlanguage: fr\n---\nbody",
		"empty body":   "---\ntitle: a\nlanguage: en\n---\n",
		"bad doc_type": "---\ntitle: a\nlanguage: en\ndoc_type: blog\n---\nbody",
	} {
		if _, err := Parse(bad); err == nil {
			t.Errorf("%s should fail", name)
		}
	}
}

func TestParseRejectsReviewDraftsUntilPermissionIsApproved(t *testing.T) {
	for name, content := range map[string]string{
		"review required license": `---
title: Draft
version: crawl-2026-11-25
language: vi
source: https://example.org/hiv-guide
doc_type: education
license: REVIEW REQUIRED
permission_status: pending
---
Draft body.`,
		"pending permission":    "---\ntitle: Draft\nlanguage: en\nlicense: MIT\npermission_status: pending\n---\nDraft body.",
		"restricted permission": "---\ntitle: Draft\nlanguage: en\nlicense: MIT\npermission_status: restricted\n---\nDraft body.",
	} {
		if _, err := Parse(content); err == nil {
			t.Errorf("%s should be rejected", name)
		}
	}
}

func TestIDsStableAndUUIDShaped(t *testing.T) {
	a, _ := Parse(sample)
	b, _ := Parse(sample)
	if a.ID != b.ID {
		t.Fatal("document id must be stable")
	}
	c := Chunks(a)
	if len(c) == 0 || len(c[0].ID) != 36 || c[0].ID[14] != '5' {
		t.Fatalf("chunk id %v", c)
	}
	if Chunks(a)[0].ID != c[0].ID {
		t.Fatal("chunk ids must be stable")
	}
}

func TestChunksPackAndSplit(t *testing.T) {
	d, _ := Parse(sample)
	if got := Chunks(d); len(got) != 1 {
		t.Fatalf("two short paragraphs fit in one passage, got %d", len(got))
	}
	long := strings.Repeat("Câu này khá dài và có dấu chấm. ", 120)
	d.Body = long + "\n\nĐoạn cuối."
	cs := Chunks(d)
	if len(cs) < 3 {
		t.Fatalf("a long paragraph must be cut, got %d", len(cs))
	}
	for _, c := range cs {
		if utf8.RuneCountInString(c.Text) > MaxChunkRunes+50 {
			t.Fatalf("passage too long: %d", utf8.RuneCountInString(c.Text))
		}
	}
}

type memCatalog struct{ sums map[string]string }

func (m *memCatalog) Checksum(_ context.Context, id string) (string, bool, error) {
	s, ok := m.sums[id]
	return s, ok, nil
}
func (m *memCatalog) Save(_ context.Context, d Doc, _ []Piece) error {
	m.sums[d.ID] = d.Checksum
	return nil
}

type memEmbed struct{ n int }

func (m *memEmbed) EmbedPassages(_ context.Context, t []string) ([][]float32, error) {
	m.n += len(t)
	out := make([][]float32, len(t))
	for i := range out {
		out[i] = []float32{1, 2}
	}
	return out, nil
}

type memIndex struct {
	deleted []string
	chunks  []Chunk
}

func (m *memIndex) Upsert(_ context.Context, c []Chunk) error {
	m.chunks = append(m.chunks, c...)
	return nil
}
func (m *memIndex) DeleteDocument(_ context.Context, id string) error {
	m.deleted = append(m.deleted, id)
	return nil
}

func TestLoaderSkipsUnchangedAndReplacesChanged(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "prep.md")
	_ = os.WriteFile(path, []byte(sample), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "ignore.pdf"), []byte("x"), 0o600)
	_ = os.WriteFile(filepath.Join(dir, "review.raw"), []byte("not a corpus file"), 0o600)
	cat, emb, idx := &memCatalog{sums: map[string]string{}}, &memEmbed{}, &memIndex{}
	l := &Loader{Catalog: cat, Embed: emb, Index: idx}

	if n, err := l.Run(context.Background(), dir); err != nil || n != 1 {
		t.Fatalf("first run: %d %v", n, err)
	}
	if n, _ := l.Run(context.Background(), dir); n != 0 {
		t.Fatal("unchanged file must be skipped")
	}
	_ = os.WriteFile(path, []byte(sample+"\nĐoạn ba mới.\n"), 0o600)
	if n, _ := l.Run(context.Background(), dir); n != 1 {
		t.Fatal("changed file must be reloaded")
	}
	if len(idx.deleted) != 2 {
		t.Fatalf("old passages must be deleted before each load, got %v", idx.deleted)
	}
	if idx.chunks[0].Language != "vi" || idx.chunks[0].Title != "Hướng dẫn PrEP" || idx.chunks[0].DocType != "guideline" {
		t.Fatalf("chunk metadata %+v", idx.chunks[0])
	}
}

func TestLoaderForceReembedsUnchangedDocuments(t *testing.T) {
	doc, err := Parse(sample)
	if err != nil {
		t.Fatal(err)
	}
	cat, emb, idx := &memCatalog{sums: map[string]string{doc.ID: doc.Checksum}}, &memEmbed{}, &memIndex{}
	loader := &Loader{Catalog: cat, Embed: emb, Index: idx, ForceReembed: true}

	loaded, err := loader.RunDocs(context.Background(), []Named{{Name: "prep.md", Doc: doc}})
	if err != nil || loaded != 1 {
		t.Fatalf("forced load: loaded=%d err=%v", loaded, err)
	}
	if emb.n != len(Chunks(doc)) || len(idx.deleted) != 1 || len(idx.chunks) != len(Chunks(doc)) {
		t.Fatalf("force effects: embedded=%d deletes=%d chunks=%d", emb.n, len(idx.deleted), len(idx.chunks))
	}
}

func TestLoaderReportsBadFile(t *testing.T) {
	dir := t.TempDir()
	_ = os.WriteFile(filepath.Join(dir, "bad.md"), []byte("no header"), 0o600)
	l := &Loader{Catalog: &memCatalog{sums: map[string]string{}}, Embed: &memEmbed{}, Index: &memIndex{}}
	if _, err := l.Run(context.Background(), dir); err == nil || !strings.Contains(err.Error(), "bad.md") {
		t.Fatalf("want an error naming the file, got %v", err)
	}
}
