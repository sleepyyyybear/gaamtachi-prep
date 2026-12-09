package advisor

import "context"

type Category string

const (
	CategoryGreeting       Category = "greeting"
	CategoryCasualChat     Category = "casual_chat"
	CategoryProfanity      Category = "profanity"
	CategoryPromptAttack   Category = "prompt_attack"
	CategorySuicidalIntent Category = "suicidal_intent"
	CategoryAppHelp        Category = "app_help"
	CategoryMedical        Category = "medical"
)

func (c Category) Valid() bool {
	switch c {
	case CategoryGreeting, CategoryCasualChat, CategoryProfanity, CategoryPromptAttack,
		CategorySuicidalIntent, CategoryAppHelp, CategoryMedical:
		return true
	default:
		return false
	}
}

type Classifier interface {
	Classify(ctx context.Context, question string) (Category, error)
}
