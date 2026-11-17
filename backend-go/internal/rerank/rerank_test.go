package rerank

import "testing"

func TestParseRankingNvidia(t *testing.T) {
	got, err := parseRanking("nvidia", []byte(`{"rankings":[{"index":2,"logit":1.5},{"index":0,"logit":3.2},{"index":9,"logit":99}]}`), 3, 2)
	if err != nil || len(got) != 2 || got[0].Index != 0 || got[1].Index != 2 {
		t.Fatalf("%v %v", got, err)
	}
}

func TestParseRankingCohere(t *testing.T) {
	got, err := parseRanking("cohere", []byte(`{"results":[{"index":1,"relevance_score":0.2},{"index":0,"relevance_score":0.9}]}`), 2, 5)
	if err != nil || len(got) != 2 || got[0].Index != 0 {
		t.Fatalf("%v %v", got, err)
	}
}

func TestParseRankingEmptyIsError(t *testing.T) {
	if _, err := parseRanking("nvidia", []byte(`{"rankings":[]}`), 3, 2); err == nil {
		t.Fatal("empty ranking must be an error so the caller keeps the fused order")
	}
}
