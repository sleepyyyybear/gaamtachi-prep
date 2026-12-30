package advisor

import (
	"strings"
	"testing"
)

func TestSystemPromptRequiresLeastToMostAnalysisAndOutputContract(t *testing.T) {
	for _, expected := range []string{
		`Write "analysis" before "answer", as 1 to 4 sub-questions ordered from simplest to hardest`,
		"Each solution is one short sentence.",
		`{"analysis": [{"question": "<sub-question>", "solution": "<short result>"}], "answer": "<your reply>", "used": [<numbers of the passages you relied on>]}`,
	} {
		if !strings.Contains(SystemPrompt, expected) {
			t.Errorf("system prompt is missing %q", expected)
		}
	}
	if strings.Contains(SystemPrompt, `{"thinking"`) {
		t.Fatal("system prompt added an unexpected reasoning output field")
	}
}
