package config

import (
	"strings"
	"testing"
)

func TestLoadHTTPHostAndPort(t *testing.T) {
	t.Run("defaults", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.HTTPHost != "" || c.HTTPPort != 8080 {
			t.Fatalf("HTTP listener = %q:%d, want :8080", c.HTTPHost, c.HTTPPort)
		}
	})

	t.Run("configured", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("HTTP_HOST", "127.0.0.1")
		t.Setenv("HTTP_PORT", "9000")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.HTTPHost != "127.0.0.1" || c.HTTPPort != 9000 {
			t.Fatalf("HTTP listener = %q:%d, want 127.0.0.1:9000", c.HTTPHost, c.HTTPPort)
		}
	})
}

func TestLoadAccountStoreSettings(t *testing.T) {
	t.Run("defaults to MySQL", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.AccountStore != "mysql" {
			t.Fatalf("AccountStore = %q, want mysql", c.AccountStore)
		}
		if c.FirestoreDatabaseID != "" {
			t.Fatalf("FirestoreDatabaseID = %q, want default database", c.FirestoreDatabaseID)
		}
	})

	t.Run("MySQL requires database URL", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("DATABASE_URL", "")

		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "DATABASE_URL is required") {
			t.Fatalf("Load() error = %v, want missing DATABASE_URL error", err)
		}
	})

	t.Run("Firestore does not require MySQL database URL", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ACCOUNT_STORE", "firestore")
		t.Setenv("DATABASE_URL", "")
		t.Setenv("FIRESTORE_PROJECT_ID", "test-project")
		t.Setenv("FIRESTORE_DATABASE_ID", "test-database")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.AccountStore != "firestore" || c.DatabaseURL != "" {
			t.Fatalf("account store config = %q, database URL %q", c.AccountStore, c.DatabaseURL)
		}
		if c.FirestoreProjectID != "test-project" {
			t.Fatalf("FirestoreProjectID = %q, want test-project", c.FirestoreProjectID)
		}
		if c.FirestoreDatabaseID != "test-database" {
			t.Fatalf("FirestoreDatabaseID = %q, want test-database", c.FirestoreDatabaseID)
		}
	})

	t.Run("Firestore requires project ID", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ACCOUNT_STORE", "firestore")
		t.Setenv("FIRESTORE_PROJECT_ID", "")

		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "FIRESTORE_PROJECT_ID is required when ACCOUNT_STORE=firestore") {
			t.Fatalf("Load() error = %v, want missing Firestore project ID error", err)
		}
	})

	t.Run("rejects unsupported store", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ACCOUNT_STORE", "unknown")

		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "ACCOUNT_STORE must be mysql or firestore") {
			t.Fatalf("Load() error = %v, want unsupported account store error", err)
		}
	})
}

func TestLoadRejectsInvalidHTTPPort(t *testing.T) {
	for _, value := range []string{"0", "65536", "not-a-port"} {
		t.Run(value, func(t *testing.T) {
			setRequiredEnv(t)
			setLegacyModelEnv(t)
			t.Setenv("HTTP_PORT", value)

			if _, err := Load(); err == nil || !strings.Contains(err.Error(), "HTTP_PORT") {
				t.Fatalf("Load() error = %v, want invalid HTTP_PORT error", err)
			}
		})
	}
}

func TestLoadKeepsLegacyProviderAndModelDefaults(t *testing.T) {
	setRequiredEnv(t)
	t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
	t.Setenv("CHAT_API_KEY", "chat-key")
	t.Setenv("CHAT_MODEL", "legacy-chat")
	t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
	t.Setenv("EMBED_API_KEY", "embed-key")
	t.Setenv("EMBED_MODEL", "legacy-embed")
	t.Setenv("EMBED_DIM", "1024")

	c, err := Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if c.RewriteProvider != "openai" || c.GenerateProvider != "openai" || c.EmbedProvider != "openai" {
		t.Fatalf("provider defaults = %q, %q, %q", c.RewriteProvider, c.GenerateProvider, c.EmbedProvider)
	}
	if c.RewriteModel != "legacy-chat" || c.GenerateModel != "legacy-chat" || c.EmbedModel != "legacy-embed" {
		t.Fatalf("model defaults = %q, %q, %q", c.RewriteModel, c.GenerateModel, c.EmbedModel)
	}
	if c.RewriteThinkingLevel != "medium" || c.RewriteTemperature != 0 || c.RewriteMaxTokens != 250 || c.GenerateThinkingLevel != "medium" || c.GenerateTemperature != 0.2 || c.GenerateMaxTokens != 700 {
		t.Fatalf("generation defaults = rewrite(%q, %v, %d), generate(%q, %v, %d)", c.RewriteThinkingLevel, c.RewriteTemperature, c.RewriteMaxTokens, c.GenerateThinkingLevel, c.GenerateTemperature, c.GenerateMaxTokens)
	}
	if c.RerankProvider != "" || c.RerankModel != "" || c.RerankMaxCandidates != 30 || c.RerankTopN != 6 {
		t.Fatalf("rerank defaults = provider %q, model %q, max candidates %d, top N %d",
			c.RerankProvider, c.RerankModel, c.RerankMaxCandidates, c.RerankTopN)
	}
	if c.AdvisorRouterProvider != "" || c.AdvisorRouterModel != "" {
		t.Fatalf("advisor router should default off: provider %q, model %q", c.AdvisorRouterProvider, c.AdvisorRouterModel)
	}
}

func TestLoadRawModelOutputLoggingFlag(t *testing.T) {
	setRequiredEnv(t)
	setLegacyModelEnv(t)

	c, err := Load()
	if err != nil {
		t.Fatalf("Load() with default flag: %v", err)
	}
	if c.LogRawModelOutput {
		t.Fatal("raw model output logging must default to disabled")
	}

	t.Setenv("ADVISOR_LOG_RAW_MODEL_OUTPUT", "true")
	c, err = Load()
	if err != nil {
		t.Fatalf("Load() with enabled flag: %v", err)
	}
	if !c.LogRawModelOutput {
		t.Fatal("raw model output logging flag was not enabled")
	}
}

func TestLoadGeminiDoesNotRequireCompatibleProviderCredentials(t *testing.T) {
	setRequiredEnv(t)
	t.Setenv("REWRITE_PROVIDER", "googleai")
	t.Setenv("REWRITE_MODEL", "gemini-flash-latest")
	t.Setenv("GENERATE_PROVIDER", "googleai")
	t.Setenv("GENERATE_MODEL", "gemini-flash-latest")
	t.Setenv("EMBED_PROVIDER", "googleai")
	t.Setenv("EMBED_MODEL", "gemini-embedding-001")
	t.Setenv("EMBED_DIM", "3072")
	t.Setenv("GEMINI_API_KEY", "test-key")
	t.Setenv("CHAT_BASE_URL", "")
	t.Setenv("CHAT_API_KEY", "")
	t.Setenv("CHAT_MODEL", "")
	t.Setenv("EMBED_BASE_URL", "")
	t.Setenv("EMBED_API_KEY", "")

	c, err := Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if c.RewriteProvider != "googleai" || c.GenerateProvider != "googleai" || c.EmbedProvider != "googleai" {
		t.Fatalf("providers = %q, %q, %q", c.RewriteProvider, c.GenerateProvider, c.EmbedProvider)
	}
}

func TestLoadRequiresCredentialsForSelectedProviders(t *testing.T) {
	t.Run("Gemini key", func(t *testing.T) {
		setRequiredEnv(t)
		t.Setenv("REWRITE_PROVIDER", "googleai")
		t.Setenv("REWRITE_MODEL", "gemini-flash-latest")
		t.Setenv("CHAT_MODEL", "legacy-chat")
		t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
		t.Setenv("CHAT_API_KEY", "chat-key")
		t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
		t.Setenv("EMBED_API_KEY", "embed-key")
		t.Setenv("EMBED_MODEL", "legacy-embed")
		t.Setenv("EMBED_DIM", "1024")
		t.Setenv("GEMINI_API_KEY", "")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "GEMINI_API_KEY is required") {
			t.Fatalf("Load() error = %v, want selected Gemini credential error", err)
		}
	})

	t.Run("invalid provider", func(t *testing.T) {
		setRequiredEnv(t)
		t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
		t.Setenv("CHAT_API_KEY", "chat-key")
		t.Setenv("CHAT_MODEL", "legacy-chat")
		t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
		t.Setenv("EMBED_API_KEY", "embed-key")
		t.Setenv("EMBED_MODEL", "legacy-embed")
		t.Setenv("EMBED_DIM", "1024")
		t.Setenv("REWRITE_PROVIDER", "compat_oai")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "REWRITE_PROVIDER must be openai or googleai") {
			t.Fatalf("Load() error = %v, want invalid provider error", err)
		}
	})
}

func TestLoadUsesIndependentOperationSettings(t *testing.T) {
	setRequiredEnv(t)
	t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
	t.Setenv("CHAT_API_KEY", "chat-key")
	t.Setenv("CHAT_MODEL", "legacy-chat")
	t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
	t.Setenv("EMBED_API_KEY", "embed-key")
	t.Setenv("EMBED_MODEL", "legacy-embed")
	t.Setenv("EMBED_DIM", "1024")
	t.Setenv("REWRITE_MODEL", "cheap-rewriter")
	t.Setenv("REWRITE_THINKING_LEVEL", "low")
	t.Setenv("REWRITE_TEMPERATURE", "0.1")
	t.Setenv("REWRITE_MAX_TOKENS", "120")
	t.Setenv("GENERATE_MODEL", "answer-model")
	t.Setenv("GENERATE_THINKING_LEVEL", "high")
	t.Setenv("GENERATE_TEMPERATURE", "0.4")
	t.Setenv("GENERATE_MAX_TOKENS", "900")

	c, err := Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if c.RewriteModel != "cheap-rewriter" || c.RewriteThinkingLevel != "low" || c.RewriteTemperature != 0.1 || c.RewriteMaxTokens != 120 {
		t.Fatalf("rewrite settings = %q, %q, %v, %d", c.RewriteModel, c.RewriteThinkingLevel, c.RewriteTemperature, c.RewriteMaxTokens)
	}
	if c.GenerateModel != "answer-model" || c.GenerateThinkingLevel != "high" || c.GenerateTemperature != 0.4 || c.GenerateMaxTokens != 900 {
		t.Fatalf("generate settings = %q, %q, %v, %d", c.GenerateModel, c.GenerateThinkingLevel, c.GenerateTemperature, c.GenerateMaxTokens)
	}
}

func TestLoadRejectsInvalidThinkingLevels(t *testing.T) {
	for _, name := range []string{"REWRITE_THINKING_LEVEL", "GENERATE_THINKING_LEVEL"} {
		for _, value := range []string{"none", "MEDIUM", "very-high"} {
			t.Run(name+"/"+value, func(t *testing.T) {
				setRequiredEnv(t)
				setLegacyModelEnv(t)
				t.Setenv(name, value)
				_, err := Load()
				if err == nil || !strings.Contains(err.Error(), name+" must be minimal, low, medium or high") {
					t.Fatalf("Load() error = %v, want invalid thinking-level error", err)
				}
			})
		}
	}
}

func TestLoadRejectsInvalidTemperatureSettings(t *testing.T) {
	for _, value := range []string{"-0.1", "2.1", "NaN", "+Inf"} {
		t.Run(value, func(t *testing.T) {
			setRequiredEnv(t)
			t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
			t.Setenv("CHAT_API_KEY", "chat-key")
			t.Setenv("CHAT_MODEL", "legacy-chat")
			t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
			t.Setenv("EMBED_API_KEY", "embed-key")
			t.Setenv("EMBED_MODEL", "legacy-embed")
			t.Setenv("REWRITE_TEMPERATURE", value)
			_, err := Load()
			if err == nil || !strings.Contains(err.Error(), "must be finite numbers from 0 to 2") {
				t.Fatalf("Load() error = %v, want invalid temperature error", err)
			}
		})
	}
}

func TestLoadRerankProviderAndSettings(t *testing.T) {
	t.Run("Decision 1", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "google_decisions")
		t.Setenv("RERANK_MODEL", "gemini-decision-1")
		t.Setenv("RERANK_MAX_CANDIDATES", "12")
		t.Setenv("GEMINI_API_KEY", "test-key")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.RerankProvider != "google_decisions" || c.RerankModel != "gemini-decision-1" || c.RerankMaxCandidates != 12 {
			t.Fatalf("rerank config = %+v", c)
		}
	})
	t.Run("missing model", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "google_decisions")
		t.Setenv("GEMINI_API_KEY", "test-key")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_MODEL must be gemini-decision-1") {
			t.Fatalf("Load() error = %v, want missing rerank model error", err)
		}
	})
	t.Run("missing Gemini key", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "google_decisions")
		t.Setenv("RERANK_MODEL", "gemini-decision-1")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "GEMINI_API_KEY is required when RERANK_PROVIDER=google_decisions") {
			t.Fatalf("Load() error = %v, want missing rerank Gemini credential error", err)
		}
	})
	t.Run("wrong model", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "google_decisions")
		t.Setenv("RERANK_MODEL", "gemini-flash-latest")
		t.Setenv("GEMINI_API_KEY", "test-key")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_MODEL must be gemini-decision-1") {
			t.Fatalf("Load() error = %v, want unsupported Decision model error", err)
		}
	})
	t.Run("prompt provider is unsupported", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "openai")
		t.Setenv("RERANK_MODEL", "rerank-chat")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_PROVIDER must be empty or google_decisions") {
			t.Fatalf("Load() error = %v, want invalid rerank provider error", err)
		}
	})
	t.Run("unknown provider", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "unknown")
		t.Setenv("RERANK_MODEL", "model")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_PROVIDER must be empty or google_decisions") {
			t.Fatalf("Load() error = %v, want invalid rerank provider error", err)
		}
	})
}

func TestLoadAdvisorRouterSettings(t *testing.T) {
	t.Run("configured independently of reranking", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ADVISOR_ROUTER_PROVIDER", "google_decisions")
		t.Setenv("ADVISOR_ROUTER_MODEL", "gemini-decision-1")
		t.Setenv("GEMINI_API_KEY", "test-key")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.AdvisorRouterProvider != "google_decisions" || c.AdvisorRouterModel != "gemini-decision-1" || c.RerankProvider != "" {
			t.Fatalf("router/reranker config = %q/%q and %q", c.AdvisorRouterProvider, c.AdvisorRouterModel, c.RerankProvider)
		}
	})
	t.Run("model required", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ADVISOR_ROUTER_PROVIDER", "google_decisions")
		t.Setenv("GEMINI_API_KEY", "test-key")
		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "ADVISOR_ROUTER_MODEL must be gemini-decision-1") {
			t.Fatalf("Load() error = %v, want missing router model error", err)
		}
	})
	t.Run("Gemini key required", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ADVISOR_ROUTER_PROVIDER", "google_decisions")
		t.Setenv("ADVISOR_ROUTER_MODEL", "gemini-decision-1")
		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "GEMINI_API_KEY is required when ADVISOR_ROUTER_PROVIDER=google_decisions") {
			t.Fatalf("Load() error = %v, want missing router credential error", err)
		}
	})
	t.Run("unsupported provider", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("ADVISOR_ROUTER_PROVIDER", "openai")
		if _, err := Load(); err == nil || !strings.Contains(err.Error(), "ADVISOR_ROUTER_PROVIDER must be empty or google_decisions") {
			t.Fatalf("Load() error = %v, want unsupported router provider error", err)
		}
	})
}

func TestLoadRejectsInvalidRerankSettings(t *testing.T) {
	setRequiredEnv(t)
	setLegacyModelEnv(t)
	t.Setenv("RERANK_MAX_CANDIDATES", "0")
	if _, err := Load(); err == nil {
		t.Fatal("Load() accepted RERANK_MAX_CANDIDATES=0")
	}
}

func setRequiredEnv(t *testing.T) {
	t.Helper()
	t.Setenv("ACCOUNT_STORE", "")
	t.Setenv("DATABASE_URL", "advisor:advisor@tcp(localhost:3306)/advisor?parseTime=true")
	t.Setenv("FIRESTORE_PROJECT_ID", "")
	t.Setenv("FIRESTORE_DATABASE_ID", "")
	t.Setenv("FIRESTORE_EMULATOR_HOST", "")
	t.Setenv("GOOGLE_CLIENT_IDS", "test-google-client")
	t.Setenv("APPLE_CLIENT_IDS", "test-apple-client")
	t.Setenv("SIGNED_FILES_DIR", "/tmp/signed")
	t.Setenv("IDENTITY_HMAC_KEY", "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=")
	t.Setenv("APP_ENV", "test")
	t.Setenv("HTTP_HOST", "")
	t.Setenv("HTTP_PORT", "")
	t.Setenv("EMBED_DIM", "1024")
	t.Setenv("REWRITE_PROVIDER", "")
	t.Setenv("REWRITE_MODEL", "")
	t.Setenv("REWRITE_THINKING_LEVEL", "")
	t.Setenv("REWRITE_TEMPERATURE", "")
	t.Setenv("REWRITE_MAX_TOKENS", "")
	t.Setenv("GENERATE_PROVIDER", "")
	t.Setenv("GENERATE_MODEL", "")
	t.Setenv("GENERATE_THINKING_LEVEL", "")
	t.Setenv("GENERATE_TEMPERATURE", "")
	t.Setenv("GENERATE_MAX_TOKENS", "")
	t.Setenv("EMBED_PROVIDER", "")
	t.Setenv("GEMINI_API_KEY", "")
	t.Setenv("GEMINI_BASE_URL", "")
	t.Setenv("ADVISOR_ROUTER_PROVIDER", "")
	t.Setenv("ADVISOR_ROUTER_MODEL", "")
	t.Setenv("RERANK_PROVIDER", "")
	t.Setenv("RERANK_MODEL", "")
	t.Setenv("RERANK_MAX_CANDIDATES", "")
	t.Setenv("RERANK_TOP_N", "")
}

func setLegacyModelEnv(t *testing.T) {
	t.Helper()
	t.Setenv("CHAT_BASE_URL", "https://chat.example/v1")
	t.Setenv("CHAT_API_KEY", "chat-key")
	t.Setenv("CHAT_MODEL", "legacy-chat")
	t.Setenv("EMBED_BASE_URL", "https://embed.example/v1")
	t.Setenv("EMBED_API_KEY", "embed-key")
	t.Setenv("EMBED_MODEL", "legacy-embed")
	t.Setenv("EMBED_DIM", "1024")
}
