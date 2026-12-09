//go:build integration

package search_test

import (
	"context"
	"fmt"
	"testing"
	"time"

	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/search"
	"github.com/gaamtachi/advisor/internal/sparse"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestQdrantHybridSearchReadsPythonIndex(t *testing.T) {
	host, grpcPort, httpPort := testkit.StartQdrant(t)
	fixtures := []testkit.QdrantFixture{
		{Title: "Headache guideline", Version: "2025", Language: "en", DocType: "guideline", Text: "Migraine and headache treatment guidance", Dense: []float32{1, 0, 0}},
		{Title: "Tension headache guideline", Version: "2025", Language: "en", DocType: "guideline", Text: "Tension headache care recommendations", Dense: []float32{0.9, 0.1, 0}},
		{Title: "Headache research", Version: "2024", Language: "en", DocType: "research", Text: "Research on headache outcomes", Dense: []float32{0, 1, 0}},
		{Title: "Hướng dẫn đau đầu", Version: "2025", Language: "vi", DocType: "guideline", Text: "Hướng dẫn điều trị đau đầu", Dense: []float32{0, 0, 1}},
	}
	pointIDs := make([]string, len(fixtures))
	documentIDs := make([]string, len(fixtures))
	for index, fixture := range fixtures {
		source := fmt.Sprintf(
			"---\ntitle: %s\nversion: %s\nlanguage: %s\ndoc_type: %s\n---\n%s",
			fixture.Title, fixture.Version, fixture.Language, fixture.DocType, fixture.Text,
		)
		document, err := corpus.Parse(source)
		if err != nil {
			t.Fatalf("parse integration fixture %q: %v", fixture.Title, err)
		}
		pieces := corpus.Chunks(document)
		if len(pieces) != 1 {
			t.Fatalf("fixture %q has %d chunks, want 1", fixture.Title, len(pieces))
		}
		pointIDs[index] = pieces[0].ID
		documentIDs[index] = document.ID
	}
	testkit.RunPythonQdrantFixture(t, host, httpPort, grpcPort, "advisor-integration", 3, fixtures)
	index, err := search.New(search.Config{Host: host, Port: grpcPort, Collection: "advisor-integration"})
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
	results, err := index.Search(ctx, []float32{1, 0, 0}, sparse.Query("migraine headache"), "en", []string{"guideline"}, 10)
	if err != nil {
		t.Fatalf("search English guidelines: %v", err)
	}
	if len(results) != 2 {
		t.Fatalf("English guideline results = %d, want 2", len(results))
	}
	for _, result := range results {
		if result.ID != pointIDs[0] && result.ID != pointIDs[1] {
			t.Fatalf("unexpected guideline result ID %q", result.ID)
		}
		if result.Language != "en" || result.DocType != "guideline" ||
			(result.ID == pointIDs[0] && result.DocumentID != documentIDs[0]) ||
			(result.ID == pointIDs[1] && result.DocumentID != documentIDs[1]) ||
			(result.ID == pointIDs[0] && result.Title != fixtures[0].Title) ||
			(result.ID == pointIDs[1] && result.Title != fixtures[1].Title) {
			t.Fatalf("filtered result = %+v, want English guideline passage", result)
		}
	}

	researchResults, err := index.Search(ctx, []float32{0, 1, 0}, sparse.Query("headache outcomes"), "en", []string{"research"}, 10)
	if err != nil {
		t.Fatalf("search research documents: %v", err)
	}
	if len(researchResults) != 1 || researchResults[0].DocType != "research" || researchResults[0].ID != pointIDs[2] {
		t.Fatalf("research filter results = %+v, want one research passage", researchResults)
	}

	noResults, err := index.Search(ctx, []float32{1, 0, 0}, sparse.Query("headache"), "fr", []string{"guideline"}, 10)
	if err != nil {
		t.Fatalf("search missing language: %v", err)
	}
	if len(noResults) != 0 {
		t.Fatalf("missing-language results = %d, want 0", len(noResults))
	}

}
