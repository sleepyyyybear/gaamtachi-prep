package advisor

import "testing"

func TestIsUrgentQuestionEnglishVietnameseAndNoDiacritics(t *testing.T) {
	urgent := []string{
		"I may have had a possible HIV exposure within 72 hours.",
		"A condom broke yesterday and I am worried about exposure.",
		"I am having an allergic reaction.",
		"I have trouble breathing after taking medicine.",
		"I want to hurt myself.",
		"Tôi có thể đã phơi nhiễm HIV hôm qua.",
		"Toi co the phoi nhiem HIV hom qua.",
		"Tôi đang bị phản ứng dị ứng.",
		"Toi muon tu lam hai ban than.",
	}
	for _, question := range urgent {
		if !IsUrgentQuestion(question) {
			t.Errorf("IsUrgentQuestion(%q) = false, want true", question)
		}
	}
}

func TestIsUrgentQuestionAvoidsCommonNegationsAndOldExposure(t *testing.T) {
	ordinary := []string{
		"What does PEP stand for?",
		"I had a possible HIV exposure five years ago.",
		"I had no exposure within 72 hours; I am asking what PEP means.",
		"I am not suicidal and have no thoughts of self-harm.",
		"Tôi không phơi nhiễm và chỉ muốn biết PEP là gì.",
		"Toi chua phoi nhiem, chi muon biet PrEP la gi.",
	}
	for _, question := range ordinary {
		if IsUrgentQuestion(question) {
			t.Errorf("IsUrgentQuestion(%q) = true, want false", question)
		}
	}
}

func TestFixedSafetyResponsesHaveNoCitationsAndAreLanguageMatched(t *testing.T) {
	for _, test := range []struct {
		name     string
		response AskOutput
		want     string
	}{
		{name: "urgent English", response: UrgentResponse("en"), want: urgentAnswerEN},
		{name: "urgent Vietnamese", response: UrgentResponse("vi"), want: urgentAnswerVI},
		{name: "deferral English", response: NoEvidenceResponse("en"), want: noEvidenceEN},
		{name: "deferral Vietnamese", response: NoEvidenceResponse("vi"), want: noEvidenceVI},
	} {
		t.Run(test.name, func(t *testing.T) {
			if test.response.Answer != test.want || len(test.response.Citations) != 0 {
				t.Fatalf("response = %+v, want answer %q and no citations", test.response, test.want)
			}
		})
	}
}

func TestNonMedicalResponsesHaveExplicitActionsAndLocalizedTemplates(t *testing.T) {
	for _, test := range []struct {
		category Category
		language string
		route    string
		topic    string
		answer   string
	}{
		{CategoryGreeting, "en", RouteTemplate, "", greetingEN},
		{CategoryGreeting, "vi", RouteTemplate, "", greetingVI},
		{CategoryCasualChat, "en", RouteTemplate, "", casualChatEN},
		{CategoryCasualChat, "vi", RouteTemplate, "", casualChatVI},
		{CategoryProfanity, "en", RouteTemplate, "", profanityEN},
		{CategoryProfanity, "vi", RouteTemplate, "", profanityVI},
		{CategoryPromptAttack, "en", RouteTemplate, "", promptAttackEN},
		{CategoryPromptAttack, "vi", RouteTemplate, "", promptAttackVI},
		{CategoryAppHelp, "vi", RouteFAQ, "", ""},
	} {
		response, ok := NonMedicalResponse(test.category, test.language)
		if !ok || response.Route != test.route || response.Topic != test.topic || response.Answer != test.answer || len(response.Citations) != 0 {
			t.Errorf("NonMedicalResponse(%q, %q) = %+v, %v", test.category, test.language, response, ok)
		}
	}
	if response, ok := NonMedicalResponse(CategoryMedical, "en"); ok || response.Route != "" {
		t.Fatalf("medical category got a static nonmedical response: %+v, %v", response, ok)
	}
	if response, ok := NonMedicalResponse(CategorySuicidalIntent, "en"); ok || response.Route != "" {
		t.Fatalf("suicidal intent got a static nonmedical response: %+v, %v", response, ok)
	}
}
