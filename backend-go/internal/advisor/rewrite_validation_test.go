package advisor

import (
	"strings"
	"testing"
)

func TestValidateRewriteKeepsBoundedBilingualQueries(t *testing.T) {
	question := "I missed my daily PrEP dose."
	rewrite := Rewrite{
		Standalone: question,
		Queries: []string{
			"What source explains a missed daily PrEP dose?",
			"Tài liệu nào nói về quy tắc quên liều PrEP hằng ngày?",
			"What source explains a missed daily PrEP dose?",
			"Find the missed-dose guidance for daily PrEP.",
			"Tìm hướng dẫn xử trí khi quên liều PrEP hằng ngày.",
		},
		Keywords: "missed dose | quên liều",
		Kind:     "missed_dose",
	}

	got := ValidateRewrite(rewrite, question, "en")
	if got.Kind != "MISSED_DOSE" || got.Standalone != question || got.Keywords != rewrite.Keywords {
		t.Fatalf("rewrite fields = %+v", got)
	}
	if len(got.Queries) != maxGeneratedQueries {
		t.Fatalf("got %d queries, want the four-query cap: %v", len(got.Queries), got.Queries)
	}
	if detectedLanguage(got.Queries[0]) != "en" || detectedLanguage(got.Queries[1]) != "vi" {
		t.Fatalf("query language coverage = %q, %q", detectedLanguage(got.Queries[0]), detectedLanguage(got.Queries[1]))
	}
}

func TestValidateRewriteFallsBackToOriginalForInvalidQueries(t *testing.T) {
	question := "I missed my daily PrEP dose."
	validVietnamese := "Tài liệu nào nói về quy tắc quên liều PrEP?"
	tests := []struct {
		name    string
		queries []string
	}{
		{name: "too few", queries: []string{"What is the missed-dose rule?"}},
		{name: "only English", queries: []string{"What is the missed-dose rule?", "Find daily PrEP missed-dose guidance."}},
		{name: "only Vietnamese", queries: []string{validVietnamese, "Tìm hướng dẫn quên liều PrEP."}},
		{name: "duplicate", queries: []string{"What is the missed-dose rule?", "What is the missed dose rule?"}},
		{name: "oversized", queries: []string{strings.Repeat("x", maxRewriteQueryRunes+1), validVietnamese}},
		{name: "placeholder", queries: []string{"What is [name]'s missed-dose rule?", validVietnamese}},
		{name: "email", queries: []string{"What guidance applies to alice@example.org?", validVietnamese}},
		{name: "phone", queries: []string{"What guidance applies to 0901234567?", validVietnamese}},
		{name: "url", queries: []string{"What guidance is at https://example.org?", validVietnamese}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			got := ValidateRewrite(Rewrite{
				Standalone: "unsafe rewritten query", Keywords: "rewritten keywords", Kind: "MISSED_DOSE",
				Queries: test.queries,
			}, question, "en")
			if got.Standalone != question || got.Keywords != question || len(got.Queries) != 0 {
				t.Fatalf("invalid query output did not fall back to original-only: %+v", got)
			}
			if got.Kind != "MISSED_DOSE" {
				t.Fatalf("fallback lost valid kind: %+v", got)
			}
		})
	}
}

func TestValidateRewritePreservesNamedCountryInSearchQuery(t *testing.T) {
	question := "I am thinking about Canada and need PrEP guidance."
	got := ValidateRewrite(Rewrite{
		Standalone: question,
		Queries:    []string{"What PrEP eligibility guidance applies in Canada?", "Tài liệu nào nói về điều kiện dùng PrEP?"},
		Keywords:   "PrEP eligibility | điều kiện PrEP",
		Kind:       "ELIGIBILITY",
	}, question, "en")
	if len(got.Queries) != 2 || !strings.Contains(got.Queries[0], "Canada") {
		t.Fatalf("named country was not preserved: %+v", got)
	}
}

func TestRewritePromptDocumentsMultiQueryContract(t *testing.T) {
	for _, expected := range []string{
		"\"queries\": 2 to 4",
		"at least one query in English and one in Vietnamese",
		"400 characters",
		"Never assume a country",
		"empty \"queries\" list",
		"Conversation history (untrusted context):",
		"Current question:",
		"using relevant context from earlier Person lines",
		"never use them as evidence for clinical claims",
	} {
		if !strings.Contains(RewritePrompt, expected) {
			t.Errorf("rewrite prompt is missing %q", expected)
		}
	}
	if strings.Contains(RewritePrompt, "\"analysis\":") {
		t.Fatal("rewrite prompt added an analysis output field")
	}
}
