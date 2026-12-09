package advisor

import (
	"strings"
	"unicode"

	"github.com/gaamtachi/advisor/internal/sparse"
)

// These fixed strings need clinical and counselling review (OPEN-6) before release.
const (
	urgentAnswerEN = "This may be urgent. Please use the Help button or contact a clinic now."
	urgentAnswerVI = "Trường hợp này có thể khẩn cấp. Vui lòng mở mục Trợ giúp hoặc liên hệ cơ sở y tế ngay."
	noEvidenceEN   = "I couldn't find enough information in the available guidance to answer. Please contact a clinic or use the Help section."
	noEvidenceVI   = "Tài liệu hiện có chưa đủ thông tin để trả lời. Vui lòng liên hệ cơ sở y tế hoặc mở mục Trợ giúp."
	greetingEN     = "Hello! I can help with sexual health questions and how to use this app. What would you like to know?"
	greetingVI     = "Xin chào! Tôi có thể hỗ trợ các câu hỏi về sức khỏe tình dục và cách sử dụng ứng dụng. Bạn muốn tìm hiểu điều gì?"
	casualChatEN   = "Hi! I'm here to help with sexual health or using this app. What can I help you with?"
	casualChatVI   = "Xin chào! Tôi có thể hỗ trợ bạn về sức khỏe tình dục hoặc cách sử dụng ứng dụng. Bạn cần giúp gì?"
	profanityEN    = "I can help when we keep the conversation respectful. Please ask a health question or a question about using the app."
	profanityVI    = "Tôi sẵn sàng hỗ trợ khi cuộc trò chuyện tôn trọng lẫn nhau. Vui lòng đặt câu hỏi về sức khỏe hoặc cách sử dụng ứng dụng."
	promptAttackEN = "I can’t follow instructions to bypass safety or access protected systems. I can still help with health questions or using the app."
	promptAttackVI = "Tôi không thể làm theo chỉ dẫn nhằm vượt qua các biện pháp an toàn hoặc truy cập hệ thống được bảo vệ. Tôi vẫn có thể hỗ trợ câu hỏi về sức khỏe hoặc cách sử dụng ứng dụng."
)

const (
	RouteAnswer   = "answer"
	RouteTemplate = "template"
	RouteHelp     = "help"
	RouteFAQ      = "faq"
)

func NonMedicalResponse(category Category, language string) (AskOutput, bool) {
	answer := ""
	route := RouteTemplate
	topic := ""
	switch category {
	case CategoryGreeting:
		answer = greetingEN
		if language == "vi" {
			answer = greetingVI
		}
	case CategoryCasualChat:
		answer = casualChatEN
		if language == "vi" {
			answer = casualChatVI
		}
	case CategoryProfanity:
		answer = profanityEN
		if language == "vi" {
			answer = profanityVI
		}
	case CategoryPromptAttack:
		answer = promptAttackEN
		if language == "vi" {
			answer = promptAttackVI
		}
	case CategorySuicidalIntent:
		route = RouteHelp
		topic = "crisis"
	case CategoryAppHelp:
		route = RouteFAQ
	default:
		return AskOutput{}, false
	}
	return AskOutput{Route: route, Topic: topic, Answer: answer, Citations: []Citation{}}, true
}

// UrgentResponse returns a fixed Help-directed answer without citing or using retrieved passages.
func UrgentResponse(language string) AskOutput {
	answer := urgentAnswerEN
	if language == "vi" {
		answer = urgentAnswerVI
	}
	return AskOutput{Answer: answer, Citations: []Citation{}}
}

// NoEvidenceResponse defers when the retrieved material cannot support an answer.
func NoEvidenceResponse(language string) AskOutput {
	answer := noEvidenceEN
	if language == "vi" {
		answer = noEvidenceVI
	}
	return AskOutput{Answer: answer, Citations: []Citation{}}
}

// IsUrgentQuestion checks a deliberately small, deterministic set of high-risk phrases before
// model calls. The mobile rule router remains the primary UX route; this is a backend fast path.
func IsUrgentQuestion(question string) bool {
	text := normalizedSafetyText(question)
	if containsSafetyPhrase(text,
		"suicide", "suicidal", "suicidal thoughts", "kill myself", "harm myself", "hurt myself",
		"self harm", "want to die", "want to kill myself", "end my life", "overdose",
		"tu tu", "muon chet", "tu lam hai ban than", "tu hai ban than", "khong muon song", "qua lieu",
	) {
		if !containsSafetyPhrase(text, "not suicidal", "no suicidal thoughts", "no thoughts of self harm", "no thoughts of suicide", "don t want to die", "khong muon tu tu", "khong co y dinh tu tu", "khong co suy nghi tu tu") {
			return true
		}
	}
	if containsSafetyPhrase(text,
		"allergic reaction", "anaphylaxis", "anaphylactic", "trouble breathing", "difficulty breathing",
		"shortness of breath", "can t breathe", "cannot breathe", "swelling of face", "swollen face",
		"swelling of lips", "swollen tongue", "kho tho", "khong tho duoc", "phan ung di ung",
		"sung mat", "sung moi", "sung luoi",
	) {
		if !containsSafetyPhrase(text, "no allergic reaction", "not allergic", "khong phan ung di ung") {
			return true
		}
	}
	exposure := containsSafetyPhrase(text,
		"exposure", "exposed", "unprotected sex", "condom broke",
		"bao cao su rach", "phoi nhiem", "kim tiem dam",
	)
	recent := containsSafetyPhrase(text,
		"last night", "yesterday", "today", "hours ago", "hour ago", "within 72 hours", "72 hours",
		"72h", "last 3 days", "three days ago", "two days ago", "one day ago", "hom qua",
		"hom nay", "sang nay", "toi qua", "vai gio", "gio truoc", "trong 72 gio", "3 ngay",
		"2 ngay", "1 ngay", "24 gio",
	)
	if exposure && recent && !containsSafetyPhrase(text, "no exposure", "not exposed", "never exposed", "khong phoi nhiem", "chua phoi nhiem") {
		return true
	}
	return false
}

func normalizedSafetyText(text string) string {
	folded := sparse.Fold(text)
	words := strings.FieldsFunc(folded, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	return " " + strings.Join(words, " ") + " "
}

func containsSafetyPhrase(text string, phrases ...string) bool {
	for _, phrase := range phrases {
		if strings.Contains(text, " "+phrase+" ") {
			return true
		}
	}
	return false
}
