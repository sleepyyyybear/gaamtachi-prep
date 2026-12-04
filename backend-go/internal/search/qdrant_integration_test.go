//go:build integration

package search_test

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/search"
	"github.com/gaamtachi/advisor/internal/sparse"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestQdrantHybridSearchAndDeletion(t *testing.T) {
	host, port := testkit.StartQdrant(t)
	index, err := search.New(search.Config{Host: host, Port: port, Collection: "advisor-integration", Dim: 3})
	if err != nil {
		t.Fatalf("create Qdrant index: %v", err)
	}
	t.Cleanup(func() {
		if err := index.Close(); err != nil {
			t.Errorf("close Qdrant index: %v", err)
		}
	})

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if err := index.Ping(ctx); err != nil {
		t.Fatalf("ping Qdrant: %v", err)
	}
	if err := index.Ensure(ctx); err != nil {
		t.Fatalf("ensure collection and payload indexes: %v", err)
	}
	if err := index.Ensure(ctx); err != nil {
		t.Fatalf("ensure existing collection: %v", err)
	}

	chunks := []corpus.Chunk{
		{ID: "11111111-1111-4111-8111-111111111111", DocumentID: "guideline-doc", Title: "Headache guideline", Version: "2025", Language: "en", DocType: "guideline", Text: "Migraine and headache treatment guidance", Dense: []float32{1, 0, 0}},
		{ID: "22222222-2222-4222-8222-222222222222", DocumentID: "guideline-doc", Title: "Headache guideline", Version: "2025", Language: "en", DocType: "guideline", Text: "Tension headache care recommendations", Dense: []float32{0.9, 0.1, 0}},
		{ID: "33333333-3333-4333-8333-333333333333", DocumentID: "research-doc", Title: "Headache research", Version: "2024", Language: "en", DocType: "research", Text: "Research on headache outcomes", Dense: []float32{0, 1, 0}},
		{ID: "44444444-4444-4444-8444-444444444444", DocumentID: "vietnamese-doc", Title: "Hướng dẫn đau đầu", Version: "2025", Language: "vi", DocType: "guideline", Text: "Hướng dẫn điều trị đau đầu", Dense: []float32{0, 0, 1}},
	}
	if err := index.Upsert(ctx, chunks); err != nil {
		t.Fatalf("upsert chunks: %v", err)
	}
	if err := index.Upsert(ctx, []corpus.Chunk{{ID: "55555555-5555-4555-8555-555555555555", Dense: []float32{1, 0}}}); err == nil || !strings.Contains(err.Error(), "dimensions") {
		t.Fatalf("upsert wrong-sized vector error = %v, want dimension error", err)
	}

	results, err := index.Search(ctx, []float32{1, 0, 0}, sparse.Query("migraine headache"), "en", []string{"guideline"}, 10)
	if err != nil {
		t.Fatalf("search English guidelines: %v", err)
	}
	if len(results) != 2 {
		t.Fatalf("English guideline results = %d, want 2", len(results))
	}
	for _, result := range results {
		if result.ID != chunks[0].ID && result.ID != chunks[1].ID {
			t.Fatalf("unexpected guideline result ID %q", result.ID)
		}
		if result.Language != "en" || result.DocType != "guideline" || result.Title != "Headache guideline" {
			t.Fatalf("filtered result = %+v, want English guideline passage", result)
		}
	}

	researchResults, err := index.Search(ctx, []float32{0, 1, 0}, sparse.Query("headache outcomes"), "en", []string{"research"}, 10)
	if err != nil {
		t.Fatalf("search research documents: %v", err)
	}
	if len(researchResults) != 1 || researchResults[0].DocType != "research" {
		t.Fatalf("research filter results = %+v, want one research passage", researchResults)
	}

	noResults, err := index.Search(ctx, []float32{1, 0, 0}, sparse.Query("headache"), "fr", []string{"guideline"}, 10)
	if err != nil {
		t.Fatalf("search missing language: %v", err)
	}
	if len(noResults) != 0 {
		t.Fatalf("missing-language results = %d, want 0", len(noResults))
	}

	if err := index.DeleteDocument(ctx, "guideline-doc"); err != nil {
		t.Fatalf("delete guideline document: %v", err)
	}
	deletedResults, err := index.Search(ctx, []float32{1, 0, 0}, sparse.Query("headache"), "en", []string{"guideline"}, 10)
	if err != nil {
		t.Fatalf("search after document deletion: %v", err)
	}
	if len(deletedResults) != 0 {
		t.Fatalf("results after deleting document = %d, want 0", len(deletedResults))
	}
}
