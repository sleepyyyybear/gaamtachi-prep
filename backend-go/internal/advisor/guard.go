package advisor

import (
	"errors"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

// MaxAnswerRunes is the phone's own limit; a longer answer is refused there.
const MaxAnswerRunes = 2048

var (
	urlRe   = regexp.MustCompile(`(?i)(https?://|www\.|\b[\w-]+\.(com|net|org|vn|io|co|info|me|app)\b)`)
	phoneRe = regexp.MustCompile(`(?:\d[\s.\-()\[\]]*){6,}`)
	marker  = regexp.MustCompile(`\[\d+\]`)
)

// ErrGuard is returned when a model answer breaks the contract the phone enforces.
var ErrGuard = errors.New("answer failed the output guard")

// Guard checks a model answer against the same rules as the app's AdvisorGuard (BACKEND_SPEC §9.3).
// supplied is the number of passages the model was shown; used are the passage numbers (1-based)
// it claims to have relied on. The returned string is the answer to send, which is the model's
// text with citation markers like "[2]" removed: the phone shows citations from the structured
// list, so inline numbers would only confuse the reader.
func Guard(answer string, used []int, supplied int) (string, error) {
	clean := strings.TrimSpace(marker.ReplaceAllString(answer, ""))
	clean = strings.Join(strings.Fields(clean), " ")
	if clean == "" || utf8.RuneCountInString(clean) > MaxAnswerRunes {
		return "", ErrGuard
	}
	if len(used) == 0 && supplied != 0 {
		return "", ErrGuard
	}
	for _, n := range used {
		if n < 1 || n > supplied {
			return "", ErrGuard
		}
	}
	if urlRe.MatchString(clean) || phoneRe.MatchString(clean) {
		return "", ErrGuard
	}
	return clean, nil
}

// Grounding returns the share of the answer's significant words that appear in the passages the
// model said it used (0 to 1). It is the cheap check from the ai-chatbot's citation_grounding
// node, kept as a number instead of a per-sentence flag: a low value means the answer says things
// the sources do not. Folding accents first keeps Vietnamese matching stable.
func Grounding(answer string, passages []string, fold func(string) string, tokens func(string) []string) float64 {
	words := significant(answer, fold, tokens)
	if len(words) == 0 {
		return 1
	}
	have := map[string]struct{}{}
	for _, p := range passages {
		for w := range significant(p, fold, tokens) {
			have[w] = struct{}{}
		}
	}
	hit := 0
	for w := range words {
		if _, ok := have[w]; ok {
			hit++
		}
	}
	return float64(hit) / float64(len(words))
}

// significant drops very short syllables and numbers-only noise. Vietnamese words are short, so
// the cut is three letters, not the four the English original uses.
func significant(s string, fold func(string) string, tokens func(string) []string) map[string]struct{} {
	out := map[string]struct{}{}
	for _, t := range tokens(fold(s)) {
		if utf8.RuneCountInString(t) < 3 || stop[t] {
			continue
		}
		allDigits := true
		for _, r := range t {
			if !unicode.IsDigit(r) {
				allDigits = false
				break
			}
		}
		if !allDigits {
			out[t] = struct{}{}
		}
	}
	return out
}

// A short list: the most common function words in either language, folded.
var stop = map[string]bool{
	"the": true, "and": true, "for": true, "with": true, "that": true, "this": true, "are": true,
	"you": true, "your": true, "can": true, "not": true, "from": true, "have": true, "has": true,
	"cua": true, "va": true, "la": true, "co": true, "cho": true, "nhung": true, "mot": true,
	"cac": true, "khi": true, "duoc": true, "nay": true, "nen": true, "ban": true,
}
