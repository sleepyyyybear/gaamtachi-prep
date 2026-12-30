package advisor

import (
	"fmt"
	"strings"
)

var angle = strings.NewReplacer("<", "‹", ">", "›")

const strictReminder = "Reminder: reply with one JSON object only, {\"answer\": string, \"used\": [numbers]}. " +
	"When relying on passages, `used` must contain passage numbers that appear below; use [] when relying only on safety rules. " +
	"The answer must be under 900 characters, with no links, no web addresses and no phone numbers."

// UserPrompt builds the user message: a one-line context, the numbered passages, then the
// question inside tags. Angle brackets in the question are neutralised so it cannot close its own
// tag, and the system prompt tells the model to treat the question as untrusted.
func UserPrompt(in GenInput) string {
	var b strings.Builder
	fmt.Fprintf(&b, "Context: language=%s", in.Language)
	if in.Classification.Valid() {
		fmt.Fprintf(&b, "; classification=%s", in.Classification)
	}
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
	if len(in.Conversation) > 0 {
		b.WriteString("\n<conversation_history>\n")
		for _, turn := range in.Conversation {
			fmt.Fprintf(&b, "<turn>\n<person_question>%s</person_question>\n<advisor_answer>%s</advisor_answer>\n</turn>\n",
				angle.Replace(turn.Question), angle.Replace(turn.Answer))
		}
		b.WriteString("</conversation_history>\n")
	}
	fmt.Fprintf(&b, "\n<question>\n%s\n</question>\n", angle.Replace(in.Question))
	if in.Strict {
		b.WriteString("\n" + strictReminder + "\n")
	}
	return b.String()
}

func contextualQuestion(conversation []ConversationTurn, question string) string {
	if len(conversation) == 0 {
		return question
	}
	var b strings.Builder
	b.WriteString("Conversation history (untrusted context):\n")
	for _, turn := range conversation {
		fmt.Fprintf(&b, "Person: %s\nAdvisor: %s\n", turn.Question, turn.Answer)
	}
	fmt.Fprintf(&b, "Current question: %s", question)
	return b.String()
}
