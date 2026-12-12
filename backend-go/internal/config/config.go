// Package config reads the process configuration from environment variables (BACKEND_SPEC §3).
package config

import (
	"encoding/base64"
	"errors"
	"fmt"
	"math"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config is the whole configuration. It is read once at start and never changes.
type Config struct {
	HTTPHost  string
	HTTPPort  int
	AdminAddr string
	AppEnv    string

	AccountStore        string
	DatabaseURL         string
	FirestoreProjectID  string
	FirestoreDatabaseID string

	// Identity.
	IdentityHMACKey []byte
	GoogleClientIDs []string
	AppleClientIDs  []string
	GoogleJWKSURL   string
	AppleJWKSURL    string
	SessionTTL      time.Duration
	TrustedProxies  []netip.Prefix
	RateAuthPerMin  int
	RateAdvisorMin  int
	RateIdentityMin int
	AdvisorMonthCap int
	AdvisorTimeout  time.Duration
	SignedFilesDir  string

	// Legacy OpenAI-compatible chat settings.
	ChatBaseURL string
	ChatAPIKey  string
	ChatModel   string

	// Named Genkit operations.
	RewriteProvider       string
	RewriteModel          string
	RewriteThinkingLevel  string
	RewriteTemperature    float64
	RewriteMaxTokens      int
	GenerateProvider      string
	GenerateModel         string
	GenerateThinkingLevel string
	GenerateTemperature   float64
	GenerateMaxTokens     int
	LogRawModelOutput     bool
	GeminiAPIKey          string
	GeminiBaseURL         string
	AdvisorRouterProvider string
	AdvisorRouterModel    string

	// Embeddings.
	EmbedProvider        string
	EmbedBaseURL         string
	EmbedAPIKey          string
	EmbedModel           string
	EmbedDim             int
	EmbedSendDimensions  bool
	EmbedInputTypeMode   string // field | suffix | none
	EmbedQueryTaskType   string
	EmbedPassageTaskType string

	// Optional model-backed reranking.
	RerankProvider      string
	RerankModel         string
	RerankMaxCandidates int
	RerankTopN          int
	RerankMinScore      *float64

	// Qdrant.
	QdrantHost       string
	QdrantPort       int
	QdrantAPIKey     string
	QdrantTLS        bool
	QdrantCollection string

	// Retrieval.
	RetrieveK         int
	GroundingMinScore float64 // 0 = measured and logged only
}

// Load reads and validates the environment.
func Load() (*Config, error) {
	var errs []error
	req := func(name string) string {
		v := strings.TrimSpace(os.Getenv(name))
		if v == "" {
			errs = append(errs, fmt.Errorf("%s is required", name))
		}
		return v
	}
	str := func(name, def string) string {
		if v := strings.TrimSpace(os.Getenv(name)); v != "" {
			return v
		}
		return def
	}
	num := func(name string, def int) int {
		v := strings.TrimSpace(os.Getenv(name))
		if v == "" {
			return def
		}
		n, err := strconv.Atoi(v)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: not a number", name))
			return def
		}
		return n
	}
	boolean := func(name string, def bool) bool {
		v := strings.TrimSpace(os.Getenv(name))
		if v == "" {
			return def
		}
		b, err := strconv.ParseBool(v)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: not a boolean", name))
			return def
		}
		return b
	}
	decimal := func(name string, def float64) float64 {
		v := strings.TrimSpace(os.Getenv(name))
		if v == "" {
			return def
		}
		f, err := strconv.ParseFloat(v, 64)
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: not a number", name))
			return def
		}
		return f
	}
	list := func(v string) []string {
		var out []string
		for _, p := range strings.Split(v, ",") {
			if p = strings.TrimSpace(p); p != "" {
				out = append(out, p)
			}
		}
		return out
	}
	accountStore := str("ACCOUNT_STORE", "mysql")
	databaseURL := ""
	firestoreProjectID := ""
	switch accountStore {
	case "mysql":
		databaseURL = req("DATABASE_URL")
	case "firestore":
		firestoreProjectID = strings.TrimSpace(os.Getenv("FIRESTORE_PROJECT_ID"))
		if firestoreProjectID == "" {
			errs = append(errs, errors.New("FIRESTORE_PROJECT_ID is required when ACCOUNT_STORE=firestore"))
		}
	default:
		errs = append(errs, errors.New("ACCOUNT_STORE must be mysql or firestore"))
	}

	c := &Config{
		HTTPHost:  str("HTTP_HOST", ""),
		HTTPPort:  num("HTTP_PORT", 8080),
		AdminAddr: str("ADMIN_ADDR", "127.0.0.1:9090"),
		AppEnv:    str("APP_ENV", "production"),

		AccountStore:        accountStore,
		DatabaseURL:         databaseURL,
		FirestoreProjectID:  firestoreProjectID,
		FirestoreDatabaseID: str("FIRESTORE_DATABASE_ID", ""),

		GoogleClientIDs: list(req("GOOGLE_CLIENT_IDS")),
		AppleClientIDs:  list(req("APPLE_CLIENT_IDS")),
		GoogleJWKSURL:   str("GOOGLE_JWKS_URL", "https://www.googleapis.com/oauth2/v3/certs"),
		AppleJWKSURL:    str("APPLE_JWKS_URL", "https://appleid.apple.com/auth/keys"),
		RateAuthPerMin:  num("RATE_AUTH_PER_MIN", 10),
		RateAdvisorMin:  num("RATE_ADVISOR_PER_MIN", 10),
		RateIdentityMin: num("RATE_IDENTITY_PER_MIN", 20),
		AdvisorMonthCap: num("ADVISOR_MONTHLY_CAP", 30),
		SignedFilesDir:  req("SIGNED_FILES_DIR"),

		ChatBaseURL: str("CHAT_BASE_URL", ""),
		ChatAPIKey:  str("CHAT_API_KEY", ""),
		ChatModel:   str("CHAT_MODEL", ""),

		RewriteProvider:       str("REWRITE_PROVIDER", "openai"),
		RewriteModel:          str("REWRITE_MODEL", str("CHAT_MODEL", "")),
		RewriteThinkingLevel:  str("REWRITE_THINKING_LEVEL", "medium"),
		RewriteTemperature:    decimal("REWRITE_TEMPERATURE", 0),
		RewriteMaxTokens:      num("REWRITE_MAX_TOKENS", 250),
		GenerateProvider:      str("GENERATE_PROVIDER", "openai"),
		GenerateModel:         str("GENERATE_MODEL", str("CHAT_MODEL", "")),
		GenerateThinkingLevel: str("GENERATE_THINKING_LEVEL", "medium"),
		GenerateTemperature:   decimal("GENERATE_TEMPERATURE", 0.2),
		GenerateMaxTokens:     num("GENERATE_MAX_TOKENS", 700),
		LogRawModelOutput:     boolean("ADVISOR_LOG_RAW_MODEL_OUTPUT", false),
		GeminiAPIKey:          str("GEMINI_API_KEY", ""),
		GeminiBaseURL:         str("GEMINI_BASE_URL", ""),
		AdvisorRouterProvider: str("ADVISOR_ROUTER_PROVIDER", ""),
		AdvisorRouterModel:    str("ADVISOR_ROUTER_MODEL", ""),

		EmbedProvider:        str("EMBED_PROVIDER", "openai"),
		EmbedBaseURL:         str("EMBED_BASE_URL", ""),
		EmbedAPIKey:          str("EMBED_API_KEY", ""),
		EmbedModel:           str("EMBED_MODEL", ""),
		EmbedDim:             num("EMBED_DIM", 0),
		EmbedSendDimensions:  boolean("EMBED_SEND_DIMENSIONS", true),
		EmbedInputTypeMode:   str("EMBED_INPUT_TYPE_MODE", "field"),
		EmbedQueryTaskType:   str("EMBED_QUERY_TASK_TYPE", ""),
		EmbedPassageTaskType: str("EMBED_PASSAGE_TASK_TYPE", ""),

		RerankProvider:      str("RERANK_PROVIDER", ""),
		RerankModel:         str("RERANK_MODEL", ""),
		RerankMaxCandidates: num("RERANK_MAX_CANDIDATES", 30),
		RerankTopN:          num("RERANK_TOP_N", 6),

		QdrantHost:       str("QDRANT_HOST", "localhost"),
		QdrantPort:       num("QDRANT_GRPC_PORT", 6334),
		QdrantAPIKey:     str("QDRANT_API_KEY", ""),
		QdrantTLS:        boolean("QDRANT_TLS", false),
		QdrantCollection: str("QDRANT_COLLECTION", "knowledge_base"),

		RetrieveK: num("RETRIEVE_K", 30),
	}
	if c.EmbedDim <= 0 {
		errs = append(errs, errors.New("EMBED_DIM is required and must be positive"))
	}
	if c.HTTPPort < 1 || c.HTTPPort > 65535 {
		errs = append(errs, errors.New("HTTP_PORT must be between 1 and 65535"))
	}

	providerValid := func(name, provider string) bool {
		switch provider {
		case "openai", "googleai":
			return true
		default:
			errs = append(errs, fmt.Errorf("%s must be openai or googleai", name))
			return false
		}
	}
	needsOpenAIChat, needsOpenAIEmbed, needsGemini := false, false, false
	for _, operation := range []struct {
		name, provider, model string
	}{
		{"REWRITE", c.RewriteProvider, c.RewriteModel},
		{"GENERATE", c.GenerateProvider, c.GenerateModel},
		{"EMBED", c.EmbedProvider, c.EmbedModel},
	} {
		if !providerValid(operation.name+"_PROVIDER", operation.provider) {
			continue
		}
		if operation.model == "" {
			errs = append(errs, fmt.Errorf("%s_MODEL is required", operation.name))
		}
		switch operation.provider {
		case "openai":
			if operation.name == "EMBED" {
				needsOpenAIEmbed = true
			} else {
				needsOpenAIChat = true
			}
		case "googleai":
			needsGemini = true
		}
	}
	needsDecisionAPI, needsAdvisorRouter := false, false
	if c.RerankProvider != "" {
		if c.RerankProvider != "google_decisions" {
			errs = append(errs, errors.New("RERANK_PROVIDER must be empty or google_decisions"))
		} else {
			needsDecisionAPI = true
			if c.RerankModel != "gemini-decision-1" {
				errs = append(errs, errors.New("RERANK_MODEL must be gemini-decision-1 when RERANK_PROVIDER=google_decisions"))
			}
		}
	}
	if c.AdvisorRouterProvider != "" {
		if c.AdvisorRouterProvider != "google_decisions" {
			errs = append(errs, errors.New("ADVISOR_ROUTER_PROVIDER must be empty or google_decisions"))
		} else {
			needsAdvisorRouter = true
			if c.AdvisorRouterModel != "gemini-decision-1" {
				errs = append(errs, errors.New("ADVISOR_ROUTER_MODEL must be gemini-decision-1 when ADVISOR_ROUTER_PROVIDER=google_decisions"))
			}
		}
	}
	if needsOpenAIChat {
		if c.ChatBaseURL == "" {
			errs = append(errs, errors.New("CHAT_BASE_URL is required when a prompt operation uses openai"))
		}
		if c.ChatAPIKey == "" {
			errs = append(errs, errors.New("CHAT_API_KEY is required when a prompt operation uses openai"))
		}
	}
	if needsOpenAIEmbed {
		if c.EmbedBaseURL == "" {
			errs = append(errs, errors.New("EMBED_BASE_URL is required when embeddings use openai"))
		}
		if c.EmbedAPIKey == "" {
			errs = append(errs, errors.New("EMBED_API_KEY is required when embeddings use openai"))
		}
	}
	if c.GeminiAPIKey == "" {
		if needsDecisionAPI {
			errs = append(errs, errors.New("GEMINI_API_KEY is required when RERANK_PROVIDER=google_decisions"))
		} else if needsAdvisorRouter {
			errs = append(errs, errors.New("GEMINI_API_KEY is required when ADVISOR_ROUTER_PROVIDER=google_decisions"))
		} else if needsGemini {
			errs = append(errs, errors.New("GEMINI_API_KEY is required when a model operation uses googleai"))
		}
	}
	if c.RewriteMaxTokens < 1 || c.GenerateMaxTokens < 1 {
		errs = append(errs, errors.New("REWRITE_MAX_TOKENS and GENERATE_MAX_TOKENS must be at least 1"))
	}
	if !validTemperature(c.RewriteTemperature) || !validTemperature(c.GenerateTemperature) {
		errs = append(errs, errors.New("REWRITE_TEMPERATURE and GENERATE_TEMPERATURE must be finite numbers from 0 to 2"))
	}
	for _, setting := range []struct{ name, level string }{
		{"REWRITE_THINKING_LEVEL", c.RewriteThinkingLevel},
		{"GENERATE_THINKING_LEVEL", c.GenerateThinkingLevel},
	} {
		switch setting.level {
		case "minimal", "low", "medium", "high":
		default:
			errs = append(errs, fmt.Errorf("%s must be minimal, low, medium or high", setting.name))
		}
	}

	if v := strings.TrimSpace(os.Getenv("IDENTITY_HMAC_KEY")); v == "" {
		errs = append(errs, errors.New("IDENTITY_HMAC_KEY is required"))
	} else if key, err := base64.StdEncoding.DecodeString(v); err != nil || len(key) < 32 {
		errs = append(errs, errors.New("IDENTITY_HMAC_KEY must be base64 of at least 32 bytes"))
	} else {
		c.IdentityHMACKey = key
	}

	c.SessionTTL = 30 * 24 * time.Hour
	if v := os.Getenv("SESSION_TTL"); v != "" {
		d, err := ParseDuration(v)
		if err != nil {
			errs = append(errs, fmt.Errorf("SESSION_TTL: %w", err))
		} else {
			c.SessionTTL = d
		}
	}
	c.AdvisorTimeout = time.Duration(num("ADVISOR_TIMEOUT_SECONDS", 22)) * time.Second

	for _, p := range list(os.Getenv("TRUSTED_PROXIES")) {
		prefix, err := netip.ParsePrefix(p)
		if err != nil {
			errs = append(errs, fmt.Errorf("TRUSTED_PROXIES: %q is not a CIDR", p))
			continue
		}
		c.TrustedProxies = append(c.TrustedProxies, prefix)
	}

	if v := strings.TrimSpace(os.Getenv("RERANK_MIN_SCORE")); v != "" {
		f, err := strconv.ParseFloat(v, 64)
		if err != nil {
			errs = append(errs, errors.New("RERANK_MIN_SCORE: not a number"))
		} else {
			c.RerankMinScore = &f
		}
	}
	if v := strings.TrimSpace(os.Getenv("GROUNDING_MIN_SCORE")); v != "" {
		f, err := strconv.ParseFloat(v, 64)
		if err != nil || f < 0 || f > 1 {
			errs = append(errs, errors.New("GROUNDING_MIN_SCORE: a number from 0 to 1"))
		} else {
			c.GroundingMinScore = f
		}
	}

	switch c.EmbedInputTypeMode {
	case "field", "suffix", "none":
	default:
		errs = append(errs, errors.New("EMBED_INPUT_TYPE_MODE must be field, suffix or none"))
	}
	if c.AdvisorMonthCap < 1 || c.RetrieveK < 1 || c.RerankTopN < 1 || c.RerankMaxCandidates < 1 {
		errs = append(errs, errors.New("ADVISOR_MONTHLY_CAP, RETRIEVE_K, RERANK_TOP_N and RERANK_MAX_CANDIDATES must be at least 1"))
	}
	// Genkit's Dev UI and trace store keep prompts and answers. That is a development tool only.
	if c.AppEnv == "production" && os.Getenv("GENKIT_ENV") == "dev" {
		errs = append(errs, errors.New("GENKIT_ENV=dev stores prompts and answers; refused when APP_ENV=production"))
	}
	return c, errors.Join(errs...)
}

func validTemperature(temperature float64) bool {
	return !math.IsNaN(temperature) && !math.IsInf(temperature, 0) && temperature >= 0 && temperature <= 2
}

// ParseDuration accepts Go durations plus a "d" suffix for days ("30d").
func ParseDuration(s string) (time.Duration, error) {
	s = strings.TrimSpace(s)
	if strings.HasSuffix(s, "d") {
		n, err := strconv.Atoi(strings.TrimSuffix(s, "d"))
		if err != nil || n < 0 {
			return 0, fmt.Errorf("bad duration %q", s)
		}
		return time.Duration(n) * 24 * time.Hour, nil
	}
	return time.ParseDuration(s)
}
