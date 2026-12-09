package advisor

import (
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/gaamtachi/advisor/internal/sparse"
)

const (
	minGeneratedQueries  = 2
	maxGeneratedQueries  = 4
	maxRewriteQueryRunes = 400
)

var (
	privatePlaceholderRe = regexp.MustCompile(`\[[^\]\r\n]{1,80}\]`)
	emailAddressRe       = regexp.MustCompile(`(?i)\b[\w.+-]+@[\w.-]+\.[a-z]{2,}\b`)
	vietnameseSignals    = wordSet("toi cua lieu thuoc quen xet nghiem khi tai truoc phong ngua viet nam nen phai dang tim kiem huong dan thoi gian quan tinh mang thai benh phoi nhiem duoc bao nhieu nao nhung voi hang ngay tac dung phac do uong dieu tri cach su dung")
	englishSignals       = wordSet("what which where when why how who does do can is are the to for from after before during about find source guideline information missed dose daily side effects testing window period eligible start stop risk care protection medicine medication within people with and or follow up clinic checking check reviewing review looking searching monitoring query exposure timing using taking regimen prevention health symptoms adherence management")
)

const vietnameseLetters = "àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ"

// ValidateRewrite keeps the current single-query fields useful while safely dropping invalid
// generated queries. Invalid query sets use the original question as the anchor.
func ValidateRewrite(rewrite Rewrite, question, language string) Rewrite {
	fallback := func(kind string) Rewrite {
		return Rewrite{Standalone: question, Keywords: question, Kind: kind}
	}
	standalone := strings.TrimSpace(rewrite.Standalone)
	kind := strings.ToUpper(strings.TrimSpace(rewrite.Kind))
	if !validRewriteKind(kind) {
		return fallback("OTHER")
	}
	if standalone == "" {
		return fallback(kind)
	}
	rewrite.Standalone = standalone
	rewrite.Kind = kind
	rewrite.Keywords = strings.TrimSpace(rewrite.Keywords)
	if rewrite.Keywords == "" {
		rewrite.Keywords = question
	}

	if len(rewrite.Queries) > 0 {
		rewrite.Queries = validQueries(rewrite.Queries, standalone, question)
		if len(rewrite.Queries) == 0 {
			return fallback(kind)
		}
	} else if kind != "OTHER" {
		return fallback(kind)
	}
	return rewrite
}

func validRewriteKind(kind string) bool {
	switch kind {
	case "SIDE_EFFECT", "MISSED_DOSE", "HOW_TO", "DEFINITION", "TESTING", "ELIGIBILITY", "EMERGENCY", "OTHER":
		return true
	default:
		return false
	}
}

func validQueries(input []string, standalone, question string) []string {
	seen := map[string]bool{canonicalText(standalone): true}
	queries := make([]string, 0, maxGeneratedQueries)
	hasEnglish, hasVietnamese := false, false
	for _, raw := range input {
		if len(queries) == maxGeneratedQueries {
			break
		}
		query := strings.TrimSpace(raw)
		if query == "" || utf8.RuneCountInString(query) > maxRewriteQueryRunes || unsafeQueryText(query) {
			continue
		}
		key := canonicalText(query)
		if key == "" || seen[key] {
			continue
		}
		language := detectedLanguage(query)
		if language == "" {
			continue
		}
		seen[key] = true
		queries = append(queries, query)
		hasEnglish = hasEnglish || language == "en"
		hasVietnamese = hasVietnamese || language == "vi"
	}
	if len(queries) < minGeneratedQueries || !hasEnglish || !hasVietnamese {
		return nil
	}
	return queries
}

func unsafeQueryText(query string) bool {
	for _, char := range query {
		if unicode.IsControl(char) {
			return true
		}
	}
	return privatePlaceholderRe.MatchString(query) || emailAddressRe.MatchString(query) || phoneRe.MatchString(query) || urlRe.MatchString(query)
}

func detectedLanguage(text string) string {
	lower := strings.ToLower(text)
	for _, char := range lower {
		if strings.ContainsRune(vietnameseLetters, char) {
			return "vi"
		}
	}
	for _, word := range sparse.Tokens(text) {
		if vietnameseSignals[word] {
			return "vi"
		}
	}
	for _, word := range sparse.Tokens(text) {
		if englishSignals[word] {
			return "en"
		}
	}
	return ""
}

func canonicalText(text string) string {
	return strings.Join(sparse.Tokens(text), " ")
}

func wordSet(groups ...string) map[string]bool {
	words := map[string]bool{}
	for _, group := range groups {
		for _, word := range strings.Fields(group) {
			words[word] = true
		}
	}
	return words
}
