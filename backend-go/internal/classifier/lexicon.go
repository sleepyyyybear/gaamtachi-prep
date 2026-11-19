package classifier

import (
	"strings"
	"unicode"
)

// Curated clinical and medical keywords/phrases (Vietnamese)
var ClinicalTermsVI = []string{
	"chẩn đoán", "triệu chứng", "nguyên nhân", "phác đồ", "biến chứng",
	"xét nghiệm", "lâm sàng", "điều trị", "bệnh nhân", "bệnh lý",
	"dược lý", "kháng thể", "kháng nguyên", "nhiễm trùng", "viêm nhiễm",
	"vắc xin", "tiêm chủng", "chỉ số", "huyết áp", "đường huyết",
	"ung thư", "khối u", "hóa trị", "xạ trị", "phẫu thuật",
	"sinh thiết", "nội soi", "siêu âm", "chụp x-quang", "chụp mri",
	"chụp ct", "cấp cứu", "hồi sức", "truyền dịch", "kháng sinh",
	"tiểu đường", "đái tháo đường", "sốt xuất huyết", "tim mạch", "đột quỵ",
	"suy thận", "suy gan", "xơ gan", "viêm phổi", "viêm gan",
	"rối loạn", "hội chứng", "tác dụng phụ", "liều dùng", "chống chỉ định",
}

// Curated administrative and non-clinical keywords/phrases (Vietnamese)
var AdminTermsVI = []string{
	"công đoàn", "đoàn thanh niên", "chứng chỉ hành nghề", "giấy phép hành nghề",
	"người thực hành", "đánh giá chất lượng", "báo cáo tài chính", "khen thưởng",
	"thi đua", "nhiệm kỳ", "đại hội", "tuyển dụng", "đấu thầu", "chào thầu",
	"tết trung thu", "ngày hội", "văn nghệ", "thể thao", "hội thi",
	"từ thiện", "trao quà", "sinh hoạt chuyên đề", "chi bộ", "đảng bộ",
	"chúc mừng năm mới", "quốc tế phụ nữ", "ngày thầy thuốc", "bảng giá viện phí",
	"đặt lịch khám", "tải ứng dụng", "hồ sơ sức khỏe điện tử", "hotline tư vấn",
}

// Curated clinical keywords/phrases (English)
var ClinicalTermsEN = []string{
	"symptom", "diagnosis", "etiology", "pathology", "treatment",
	"prognosis", "clinical trial", "pharmacotherapy", "complication", "biomarker",
	"therapy", "syndrome", "disorder", "infection", "vaccine",
	"antibody", "antigen", "adverse effect", "dosage", "contraindication",
	"pathogen", "hypertension", "diabetes", "cardiovascular", "oncology",
	"carcinoma", "biopsy", "endoscopy", "radiology", "magnetic resonance",
	"computed tomography", "laboratory test", "blood count", "pathophysiology",
}

// Curated administrative and non-clinical keywords/phrases (English)
var AdminTermsEN = []string{
	"terms of use", "privacy policy", "copyright notice", "disclaimer",
	"annual report", "financial statement", "board of directors", "governance",
	"career opportunity", "job opening", "recruitment", "procurement", "tender",
	"press release", "newsletter subscription", "donation", "fundraising",
	"cookie policy", "site directory", "all rights reserved",
}

// LexiconScorer evaluates medical text using classical domain lexicons.
type LexiconScorer struct{}

func NewLexiconScorer() *LexiconScorer {
	return &LexiconScorer{}
}

// MatchCounts returns the count of clinical and administrative matches found in text.
func (s *LexiconScorer) MatchCounts(text string, lang string) (clinMatches int, adminMatches int) {
	lower := strings.ToLower(text)

	var clinTerms, adminTerms []string
	if lang == "en" {
		clinTerms = ClinicalTermsEN
		adminTerms = AdminTermsEN
	} else {
		clinTerms = ClinicalTermsVI
		adminTerms = AdminTermsVI
	}

	for _, term := range clinTerms {
		if strings.Contains(lower, term) {
			clinMatches++
		}
	}
	for _, term := range adminTerms {
		if strings.Contains(lower, term) {
			adminMatches++
		}
	}
	return clinMatches, adminMatches
}

// Score computes a clinical confidence score between 0.0 and 1.0.
// A score >= 0.70 with strong clinical matches indicates a confident clinical document.
// A score <= 0.30 with admin matches indicates administrative/non-clinical noise.
func (s *LexiconScorer) Score(text string, lang string) (score float64, clinCount, adminCount int) {
	clin, admin := s.MatchCounts(text, lang)
	total := clin + admin
	if total == 0 {
		return 0.50, 0, 0 // Neutral uncertainty
	}

	// Calculate weighted ratio: penalize presence of administrative terms
	score = float64(clin) / float64(clin+admin*2)
	return score, clin, admin
}

// CleanBoilerplate performs structural regex/token cleaning on Markdown content.
func CleanBoilerplate(body string) string {
	paras := strings.Split(body, "\n\n")
	var kept []string

	for _, p := range paras {
		trimmed := strings.TrimSpace(p)
		if trimmed == "" {
			continue
		}
		lower := strings.ToLower(trimmed)

		// Discard marketing CTAs and hotlines if line is relatively short
		if len([]rune(trimmed)) < 250 {
			if strings.Contains(lower, "đặt lịch") ||
				strings.Contains(lower, "hotline") ||
				strings.Contains(lower, "tải ứng dụng") ||
				strings.Contains(lower, "book appointment") ||
				strings.Contains(lower, "fanpage") ||
				strings.Contains(lower, "bấm vào đây để xem") {
				continue
			}
		}
		kept = append(kept, trimmed)
	}

	return strings.Join(kept, "\n\n")
}

// ExtractLead returns the title and the first few content paragraphs.
func ExtractLead(content string) (title string, lang string, frontmatter string, body string, leadText string) {
	lang = "vi"
	parts := strings.SplitN(content, "---\n", 3)
	if len(parts) >= 3 {
		frontmatter = "---\n" + parts[1] + "---\n\n"
		body = parts[2]

		lines := strings.Split(parts[1], "\n")
		for _, l := range lines {
			if strings.HasPrefix(l, "language:") {
				lang = strings.TrimSpace(strings.TrimPrefix(l, "language:"))
			}
			if strings.HasPrefix(l, "title:") {
				title = strings.TrimSpace(strings.TrimPrefix(l, "title:"))
			}
		}
	} else {
		body = content
	}

	paras := strings.Split(body, "\n\n")
	var leadParts []string
	if title != "" {
		leadParts = append(leadParts, title)
	}
	for _, p := range paras {
		t := strings.TrimSpace(p)
		if len(t) > 30 {
			leadParts = append(leadParts, t)
			if len(leadParts) >= 4 {
				break
			}
		}
	}
	leadText = strings.Join(leadParts, ". ")
	return title, lang, frontmatter, body, leadText
}

// IsIndexPage checks if the link-to-text density is excessively high (hub/index/directory page).
func IsIndexPage(body string) bool {
	totalLen := len([]rune(body))
	if totalLen < 500 {
		return false
	}

	// Approximate link character count: markdown [anchor](url)
	var linkChars int
	inBracket := false
	var bracketRunes []rune

	for i := 0; i < len(body); i++ {
		ch := body[i]
		if ch == '[' {
			inBracket = true
			bracketRunes = nil
		} else if ch == ']' && inBracket {
			inBracket = false
			linkChars += len(bracketRunes)
		} else if inBracket {
			bracketRunes = append(bracketRunes, rune(ch))
		}
	}

	ratio := float64(linkChars) / float64(totalLen+1)
	return ratio > 0.35 && totalLen > 800
}

func isASCIIAlpha(r rune) bool {
	return unicode.IsLetter(r)
}
