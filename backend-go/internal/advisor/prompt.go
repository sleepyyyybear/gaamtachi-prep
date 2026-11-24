package advisor

import (
	"fmt"
	"strings"
)

var angle = strings.NewReplacer("<", "‹", ">", "›")

const strictReminder = "Reminder: reply with one JSON object only, {\"answer\": string, \"used\": [numbers]}. " +
	"`used` must contain at least one passage number that appears below. " +
	"The answer must be under 900 characters, with no links, no web addresses and no phone numbers."

// UserPrompt builds the user message: a one-line context, the numbered passages, then the
// question inside tags. Angle brackets in the question are neutralised so it cannot close its own
// tag, and the system prompt tells the model to treat the question as untrusted.
func UserPrompt(in GenInput) string {
	var b strings.Builder
	fmt.Fprintf(&b, "Context: language=%s", in.Language)
	if in.Streak > 0 {
		fmt.Fprintf(&b, "; adherence streak=%d days", in.Streak)
	}
	if in.Regimen != "" {
		fmt.Fprintf(&b, "; regimen=%s", angle.Replace(in.Regimen))
	}
	if in.Kind != "" && in.Kind != "OTHER" {
		fmt.Fprintf(&b, "; topic=%s", in.Kind)
	}
	b.WriteString("\n\nPassages:\n")
	for i, p := range in.Passages {
		dt := p.DocType
		if dt == "" {
			dt = "guideline"
		}
		fmt.Fprintf(&b, "<passage n=\"%d\" type=%q source=%q>\n%s\n</passage>\n", i+1, dt, angle.Replace(p.Title), p.Text)
	}
	fmt.Fprintf(&b, "\n<question>\n%s\n</question>\n", angle.Replace(in.Question))
	if in.Strict {
		b.WriteString("\n" + strictReminder + "\n")
	}
	return b.String()
}
