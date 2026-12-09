package advisor

import "testing"

func TestFuseRankedPassagesUsesWeightedRRF(t *testing.T) {
	a, b, c := testPassage("a"), testPassage("b"), testPassage("c")
	d, e := testPassage("d"), testPassage("e")
	got := fuseRankedPassages(
		[][]Passage{{a, b, c}, {d, a}, {e, b}},
		[]float64{2, 1, 1}, reciprocalRankConstant,
	)
	wantIDs := []string{"a", "b", "c", "d", "e"}
	assertPassageIDs(t, got, wantIDs)
}

func TestFuseRankedPassagesDeduplicatesIDsAndNormalizedText(t *testing.T) {
	got := fuseRankedPassages(
		[][]Passage{
			{
				{ID: "shared", Text: "Shared   passage text"},
				{ID: "shared", Text: "A duplicate ID with other text"},
				{ID: "same-text", Text: " shared passage TEXT "},
				{ID: "other", Text: "Unique passage text"},
			},
			{
				{ID: "another-id", Text: "SHARED passage text"},
				{ID: "last", Text: "Final distinct passage"},
			},
		},
		[]float64{2, 1}, reciprocalRankConstant,
	)
	assertPassageIDs(t, got, []string{"shared", "other", "last"})
}

func TestFuseRankedPassagesBreaksTiesDeterministically(t *testing.T) {
	first := testPassage("z-id")
	second := testPassage("a-id")
	got := fuseRankedPassages([][]Passage{{first}, {second}}, []float64{1, 1}, reciprocalRankConstant)
	assertPassageIDs(t, got, []string{"a-id", "z-id"})
}

func testPassage(id string) Passage {
	return Passage{ID: id, Title: "Guideline " + id, Text: "Passage " + id}
}

func assertPassageIDs(t *testing.T, passages []Passage, want []string) {
	t.Helper()
	if len(passages) != len(want) {
		t.Fatalf("got %d passages, want %d: %+v", len(passages), len(want), passages)
	}
	for i, passage := range passages {
		if passage.ID != want[i] {
			t.Fatalf("passage IDs = %v, want %v", passageIDs(passages), want)
		}
	}
}

func passageIDs(passages []Passage) []string {
	ids := make([]string, len(passages))
	for i, passage := range passages {
		ids[i] = passage.ID
	}
	return ids
}
