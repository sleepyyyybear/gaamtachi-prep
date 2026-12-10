package corpus

import (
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
	if err != nil || d.Title != "Hướng dẫn PrEP" || d.Version != "2024" || d.Language != "vi" || d.ID == "" {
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
