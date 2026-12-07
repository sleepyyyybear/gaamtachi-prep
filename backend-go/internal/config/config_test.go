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
	if c.RewriteTemperature != 0 || c.RewriteMaxTokens != 250 || c.GenerateTemperature != 0.2 || c.GenerateMaxTokens != 700 {
		t.Fatalf("generation defaults = rewrite(%v, %d), generate(%v, %d)", c.RewriteTemperature, c.RewriteMaxTokens, c.GenerateTemperature, c.GenerateMaxTokens)
	}
	if c.RerankProvider != "" || c.RerankModel != "" || c.RerankTemperature != 0 || c.RerankMaxTokens != 256 || c.RerankMaxCandidates != 20 || c.RerankTopN != 5 {
		t.Fatalf("rerank defaults = provider %q, model %q, temperature %v, max tokens %d, max candidates %d, top N %d",
			c.RerankProvider, c.RerankModel, c.RerankTemperature, c.RerankMaxTokens, c.RerankMaxCandidates, c.RerankTopN)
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
	t.Setenv("REWRITE_TEMPERATURE", "0.1")
	t.Setenv("REWRITE_MAX_TOKENS", "120")
	t.Setenv("GENERATE_MODEL", "answer-model")
	t.Setenv("GENERATE_TEMPERATURE", "0.4")
	t.Setenv("GENERATE_MAX_TOKENS", "900")

	c, err := Load()
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if c.RewriteModel != "cheap-rewriter" || c.RewriteTemperature != 0.1 || c.RewriteMaxTokens != 120 {
		t.Fatalf("rewrite settings = %q, %v, %d", c.RewriteModel, c.RewriteTemperature, c.RewriteMaxTokens)
	}
	if c.GenerateModel != "answer-model" || c.GenerateTemperature != 0.4 || c.GenerateMaxTokens != 900 {
		t.Fatalf("generate settings = %q, %v, %d", c.GenerateModel, c.GenerateTemperature, c.GenerateMaxTokens)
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
	t.Run("Google AI profile", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "googleai")
		t.Setenv("RERANK_MODEL", "gemma-4-26b-a4b-it")
		t.Setenv("RERANK_TEMPERATURE", "0.1")
		t.Setenv("RERANK_MAX_TOKENS", "320")
		t.Setenv("RERANK_MAX_CANDIDATES", "12")
		t.Setenv("GEMINI_API_KEY", "test-key")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.RerankProvider != "googleai" || c.RerankModel != "gemma-4-26b-a4b-it" || c.RerankTemperature != 0.1 || c.RerankMaxTokens != 320 || c.RerankMaxCandidates != 12 {
			t.Fatalf("rerank config = %+v", c)
		}
	})
	t.Run("compatible profile", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "openai")
		t.Setenv("RERANK_MODEL", "rerank-chat")

		c, err := Load()
		if err != nil {
			t.Fatalf("Load() error = %v", err)
		}
		if c.RerankProvider != "openai" || c.RerankModel != "rerank-chat" {
			t.Fatalf("rerank route = %q/%q", c.RerankProvider, c.RerankModel)
		}
	})
	t.Run("missing model", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "googleai")
		t.Setenv("GEMINI_API_KEY", "test-key")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_MODEL is required") {
			t.Fatalf("Load() error = %v, want missing rerank model error", err)
		}
	})
	t.Run("missing Gemini key", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "googleai")
		t.Setenv("RERANK_MODEL", "gemma-4-26b-a4b-it")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "GEMINI_API_KEY is required") {
			t.Fatalf("Load() error = %v, want missing rerank Gemini credential error", err)
		}
	})
	t.Run("missing compatible chat credentials", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "openai")
		t.Setenv("RERANK_MODEL", "rerank-chat")
		t.Setenv("CHAT_BASE_URL", "")
		t.Setenv("CHAT_API_KEY", "")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "CHAT_BASE_URL is required") || !strings.Contains(err.Error(), "CHAT_API_KEY is required") {
			t.Fatalf("Load() error = %v, want compatible chat credential errors", err)
		}
	})
	t.Run("invalid provider", func(t *testing.T) {
		setRequiredEnv(t)
		setLegacyModelEnv(t)
		t.Setenv("RERANK_PROVIDER", "unknown")
		t.Setenv("RERANK_MODEL", "model")
		_, err := Load()
		if err == nil || !strings.Contains(err.Error(), "RERANK_PROVIDER must be openai or googleai") {
			t.Fatalf("Load() error = %v, want invalid rerank provider error", err)
		}
	})
}

func TestLoadRejectsInvalidRerankSettings(t *testing.T) {
	for name, value := range map[string]string{
		"RERANK_MAX_TOKENS":     "0",
		"RERANK_MAX_CANDIDATES": "0",
	} {
		t.Run(name, func(t *testing.T) {
			setRequiredEnv(t)
			setLegacyModelEnv(t)
			t.Setenv(name, value)
			if _, err := Load(); err == nil {
				t.Fatalf("Load() accepted %s=%s", name, value)
			}
		})
	}
	setRequiredEnv(t)
	setLegacyModelEnv(t)
	t.Setenv("RERANK_TEMPERATURE", "2.1")
	if _, err := Load(); err == nil || !strings.Contains(err.Error(), "RERANK_TEMPERATURE") {
		t.Fatalf("Load() error = %v, want invalid rerank temperature error", err)
	}
}

func setRequiredEnv(t *testing.T) {
	t.Helper()
	t.Setenv("DATABASE_URL", "advisor:advisor@tcp(localhost:3306)/advisor?parseTime=true")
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
	t.Setenv("REWRITE_TEMPERATURE", "")
	t.Setenv("REWRITE_MAX_TOKENS", "")
	t.Setenv("GENERATE_PROVIDER", "")
	t.Setenv("GENERATE_MODEL", "")
	t.Setenv("GENERATE_TEMPERATURE", "")
	t.Setenv("GENERATE_MAX_TOKENS", "")
	t.Setenv("EMBED_PROVIDER", "")
	t.Setenv("GEMINI_API_KEY", "")
	t.Setenv("GEMINI_BASE_URL", "")
	t.Setenv("RERANK_PROVIDER", "")
	t.Setenv("RERANK_MODEL", "")
	t.Setenv("RERANK_TEMPERATURE", "")
	t.Setenv("RERANK_MAX_TOKENS", "")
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
