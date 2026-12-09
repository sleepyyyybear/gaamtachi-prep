package advisor

import "testing"

func TestSelectFinalPassagesCapsDocumentsAndReservesGuidelines(t *testing.T) {
	passages := []Passage{
		{ID: "b1", DocumentID: "book-a", DocType: "book", Text: "Book passage one"},
		{ID: "b2", DocumentID: "book-a", DocType: "book", Text: "Book passage two"},
		{ID: "b3", DocumentID: "book-a", DocType: "book", Text: "Book passage three"},
		{ID: "b4", DocumentID: "book-a", DocType: "book", Text: "Book passage four"},
		{ID: "g1", DocumentID: "guideline-a", DocType: "guideline", Text: "Guideline passage one"},
		{ID: "x1", DocumentID: "book-b", DocType: "book", Text: "Another book passage"},
		{ID: "g2", DocumentID: "guideline-b", DocType: "guideline", Text: "Guideline passage two"},
	}
	got := selectFinalPassages(passages, 6, 3, 2)
	assertPassageIDs(t, got, []string{"b1", "b2", "b3", "g1", "x1", "g2"})
	bookCount := 0
	guidelineCount := 0
	for _, passage := range got {
		if passage.DocumentID == "book-a" {
			bookCount++
		}
		if passage.DocType == "guideline" {
			guidelineCount++
		}
	}
	if bookCount != 3 || guidelineCount < 2 {
		t.Fatalf("selection has %d passages from book-a and %d guidelines", bookCount, guidelineCount)
	}
}

func TestLimitCandidatesPerDocumentKeepsRankOrderAndBound(t *testing.T) {
	passages := []Passage{
		{ID: "a1", DocumentID: "doc-a", Text: "A one"},
		{ID: "a2", DocumentID: "doc-a", Text: "A two"},
		{ID: "a3", DocumentID: "doc-a", Text: "A three"},
		{ID: "a4", DocumentID: "doc-a", Text: "A four"},
		{ID: "b1", DocumentID: "doc-b", Text: "B one"},
		{ID: "b2", DocumentID: "doc-b", Text: "B two"},
	}
	got := limitCandidatesPerDocument(passages, 4, 3)
	assertPassageIDs(t, got, []string{"a1", "a2", "a3", "b1"})
}

func TestSelectionDeduplicatesPassagesAndBoundsFinalCount(t *testing.T) {
	passages := []Passage{
		{ID: "a", DocumentID: "doc-a", DocType: "guideline", Text: "Shared   passage text"},
		{ID: "b", DocumentID: "doc-b", DocType: "guideline", Text: " shared passage TEXT "},
		{ID: "c", DocumentID: "doc-c", DocType: "book", Text: "Unique passage text"},
		{ID: "d", DocumentID: "doc-d", DocType: "book", Text: "Fourth passage text"},
		{ID: "e", DocumentID: "doc-e", DocType: "book", Text: "Fifth passage text"},
		{ID: "f", DocumentID: "doc-f", DocType: "book", Text: "Sixth passage text"},
		{ID: "g", DocumentID: "doc-g", DocType: "book", Text: "Seventh passage text"},
	}
	got := selectFinalPassages(passages, 10, 3, 2)
	assertPassageIDs(t, got, []string{"a", "c", "d", "e", "f", "g"})
}
