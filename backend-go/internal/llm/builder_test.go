package llm

import (
	"context"
	"math"
	"strings"
	"testing"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestProviderRegistryResolvesStrategies(t *testing.T) {
	registry := newProviderRegistry()
	for _, name := range []string{"openai", "googleai"} {
		if _, err := registry.strategy(name); err != nil {
			t.Errorf("strategy(%q) error = %v", name, err)
		}
	}
	if _, err := registry.strategy("unknown"); err == nil || !strings.Contains(err.Error(), "unsupported model provider") {
		t.Fatalf("unknown strategy error = %v", err)
	}
}

func TestBuildModelsKeepsLegacyRoutes(t *testing.T) {
	stub := testkit.NewOpenAIStub(t, []float32{0.1, 0.2, 0.3})
	g, chatModel, queryService, rewriteService, embedService, rerankService, err := BuildModels(context.Background(), &config.Config{
		ChatBaseURL: stub.BaseURL(), ChatAPIKey: "chat-key", ChatModel: "legacy-chat",
		EmbedBaseURL: stub.BaseURL(), EmbedAPIKey: "embed-key", EmbedModel: "legacy-embed",
		EmbedDim: 3, EmbedSendDimensions: true, EmbedInputTypeMode: "field",
	})
	if err != nil {
		t.Fatalf("BuildModels() error = %v", err)
	}
	if g == nil || chatModel == nil || rewriteService == nil || queryService == nil || embedService == nil {
		t.Fatalf("incomplete model components: %v %v %v %v %v", g, chatModel, queryService, rewriteService, embedService)
	}
	if rerankService != nil {
		t.Fatal("rerank service should be nil when RERANK_PROVIDER is unset")
	}
	rewriteProfile := chatModel.generationProfiles[rewriteProfileName]
	queryProfile := chatModel.generationProfiles[queryProfileName]
	if rewriteProfile.modelName != "chat/legacy-chat" || queryProfile.modelName != "chat/legacy-chat" {
		t.Fatalf("legacy prompt routes = %q, %q", rewriteProfile.modelName, queryProfile.modelName)
	}
	if rewriteProfile.config["max_tokens"] != 250 || queryProfile.config["max_tokens"] != 700 {
		t.Fatalf("legacy generation settings = %+v, %+v", rewriteProfile.config, queryProfile.config)
	}
	if _, ok := chatModel.generationProfiles[rerankProfileName]; ok {
		t.Fatal("rerank profile should be disabled when RERANK_PROVIDER is unset")
	}
}

func TestBuildModelsConfiguresIndependentRerankProfile(t *testing.T) {
	for _, test := range []struct {
		name             string
		provider         string
		model            string
		wantModel        string
		wantTokenSetting string
	}{
		{name: "Google AI", provider: "googleai", model: "gemma-4-26b-a4b-it", wantModel: "googleai/gemma-4-26b-a4b-it", wantTokenSetting: "maxOutputTokens"},
		{name: "OpenAI", provider: "openai", model: "rerank-model", wantModel: "chat/rerank-model", wantTokenSetting: "max_tokens"},
	} {
		t.Run(test.name, func(t *testing.T) {
			cfg := &config.Config{
				ChatBaseURL: "https://chat.example/v1", ChatAPIKey: "chat-key", ChatModel: "legacy-chat",
				EmbedBaseURL: "https://embed.example/v1", EmbedAPIKey: "embed-key", EmbedModel: "embed-model",
				EmbedDim: 3, RerankProvider: test.provider, RerankModel: test.model,
				RerankTemperature: 0.15, RerankMaxTokens: 180,
			}
			if test.provider == "googleai" {
				cfg.GeminiAPIKey = "test-key"
			}
			_, chatModel, _, _, _, rerankService, err := BuildModels(context.Background(), cfg)
			if err != nil {
				t.Fatalf("BuildModels() error = %v", err)
			}
			profile, ok := chatModel.generationProfiles[rerankProfileName]
			if !ok {
				t.Fatal("rerank profile missing")
			}
			if rerankService == nil {
				t.Fatal("rerank service missing for selected provider")
			}
			if profile.modelName != test.wantModel || profile.config["temperature"] != 0.15 || profile.config[test.wantTokenSetting] != 180 {
				t.Fatalf("rerank profile = %+v, want model %q and settings %q", profile, test.wantModel, test.wantTokenSetting)
			}
			if chatModel.generationProfiles[rewriteProfileName].modelName == profile.modelName || chatModel.generationProfiles[queryProfileName].modelName == profile.modelName {
				t.Fatal("rerank profile should be independently model-configured")
			}
		})
	}
}

func TestBuildModelsComposesGoogleAndCompatibleProviders(t *testing.T) {
	stub := testkit.NewOpenAIStub(t, []float32{0.1, 0.2, 0.3})
	_, chatModel, _, _, _, _, err := BuildModels(context.Background(), &config.Config{
		ChatBaseURL: stub.BaseURL(), ChatAPIKey: "chat-key", ChatModel: "legacy-chat",
		EmbedModel: "gemini-embedding-001", EmbedProvider: "googleai", EmbedDim: 3,
		GeminiAPIKey: "test-key", RewriteProvider: "googleai", RewriteModel: "gemini-flash-latest",
		GenerateProvider: "openai", GenerateModel: "low-cost-chat",
	})
	if err != nil {
		t.Fatalf("BuildModels() error = %v", err)
	}
	if chatModel.generationProfiles[rewriteProfileName].modelName != "googleai/gemini-flash-latest" {
		t.Fatalf("rewrite route = %q", chatModel.generationProfiles[rewriteProfileName].modelName)
	}
	if chatModel.generationProfiles[queryProfileName].modelName != "chat/low-cost-chat" {
		t.Fatalf("generation route = %q", chatModel.generationProfiles[queryProfileName].modelName)
	}
	embeddingProfile := chatModel.embeddingProfiles[embeddingProfileName]
	if embeddingProfile.provider != "googleai" || embeddingProfile.dim != 3 {
		t.Fatalf("embedding route = %q, dimension %d", embeddingProfile.provider, embeddingProfile.dim)
	}
}

func TestChatModelRoutesNamedProfilesToolsAndEmbeddingRoles(t *testing.T) {
	ctx := context.Background()
	gemini := testkit.NewGeminiStub(t, []float32{0.1, 0.2, 0.3},
		`{"standalone":"persistent headache","keywords":"headache care","kind":"SYMPTOM"}`)
	compatible := testkit.NewOpenAIStub(t, nil, `{"answer":"Follow the clinical guidance.","used":[1]}`)
	g, chatModel, _, _, _, _, err := BuildModels(ctx, &config.Config{
		ChatBaseURL: compatible.BaseURL(), ChatAPIKey: "compat-key", ChatModel: "old-chat",
		RewriteProvider: "googleai", RewriteModel: "gemini-flash-latest",
		RewriteTemperature: 0.1, RewriteMaxTokens: 140,
		GenerateProvider: "openai", GenerateModel: "budget-answer-model",
		GenerateTemperature: 0.4, GenerateMaxTokens: 520,
		GeminiAPIKey: "gemini-key", GeminiBaseURL: gemini.BaseURL(),
		EmbedProvider: "googleai", EmbedModel: "gemini-embedding-001", EmbedDim: 3,
		EmbedQueryTaskType: "RETRIEVAL_QUERY", EmbedPassageTaskType: "RETRIEVAL_DOCUMENT",
	})
	if err != nil {
		t.Fatalf("BuildModels(): %v", err)
	}
	tool := genkit.DefineTool(g, "testTool", "Test-only tool", func(_ *ai.ToolContext, input string) (string, error) {
		return input, nil
	})
	rewrite := advisor.Rewrite{}
	rewriteResult, err := chatModel.Generate(ctx, GenerateRequest{
		Profile: rewriteProfileName, System: "rewrite system", Prompt: "rewrite prompt",
		Output: &rewrite, Tools: []ai.ToolRef{tool},
	})
	if err != nil {
		t.Fatalf("ChatModel.Generate(rewrite): %v", err)
	}
	if !rewriteResult.HasOutput || rewrite.Standalone != "persistent headache" {
		t.Fatalf("rewrite result = %+v, output=%+v", rewriteResult, rewrite)
	}
	answer := advisor.GenOutput{}
	answerResult, err := chatModel.Generate(ctx, GenerateRequest{
		Profile: queryProfileName, System: "answer system", Prompt: "answer prompt", Output: &answer,
	})
	if err != nil {
		t.Fatalf("ChatModel.Generate(query): %v", err)
	}
	if !answerResult.HasOutput || answer.Answer != "Follow the clinical guidance." {
		t.Fatalf("answer result = %+v, output=%+v", answerResult, answer)
	}
	query, err := chatModel.Embed(ctx, EmbedRequest{
		Profile: embeddingProfileName, Role: queryEmbeddingRole, Texts: []string{"query"},
	})
	if err != nil {
		t.Fatalf("ChatModel.Embed(query): %v", err)
	}
	passages, err := chatModel.Embed(ctx, EmbedRequest{
		Profile: embeddingProfileName, Role: passageEmbeddingRole, Texts: []string{"passage"},
	})
	if err != nil {
		t.Fatalf("ChatModel.Embed(passage): %v", err)
	}
	if len(query.Vectors) != 1 || len(query.Vectors[0]) != 3 || len(passages.Vectors) != 1 || len(passages.Vectors[0]) != 3 {
		t.Fatalf("embedding outputs: query=%v passage=%v", query.Vectors, passages.Vectors)
	}

	var geminiGeneration map[string]any
	var queryTaskType, passageTaskType string
	for _, request := range gemini.Requests() {
		switch {
		case strings.Contains(request.Path, ":generateContent"):
			geminiGeneration = request.Body
		case strings.Contains(request.Path, ":batchEmbedContents"):
			embedRequests, ok := request.Body["requests"].([]any)
			if !ok {
				t.Fatalf("Gemini embedding request has no batch: %+v", request.Body)
			}
			for _, raw := range embedRequests {
				embedRequest := raw.(map[string]any)
				switch embedRequest["taskType"] {
				case "RETRIEVAL_QUERY":
					queryTaskType = "RETRIEVAL_QUERY"
				case "RETRIEVAL_DOCUMENT":
					passageTaskType = "RETRIEVAL_DOCUMENT"
				}
			}
		}
	}
	if geminiGeneration == nil || !strings.Contains(gemini.Requests()[0].Path, "gemini-flash-latest") {
		t.Fatalf("Gemini generation request = %+v", geminiGeneration)
	}
	if _, ok := geminiGeneration["tools"]; !ok {
		t.Fatalf("Gemini rewrite request did not include its configured tool: %+v", geminiGeneration)
	}
	generationConfig, ok := geminiGeneration["generationConfig"].(map[string]any)
	if !ok || generationConfig["temperature"] != 0.1 || generationConfig["maxOutputTokens"] != float64(140) {
		t.Fatalf("Gemini rewrite config = %+v", geminiGeneration["generationConfig"])
	}
	if queryTaskType != "RETRIEVAL_QUERY" || passageTaskType != "RETRIEVAL_DOCUMENT" {
		t.Fatalf("embedding task types: query=%q passage=%q", queryTaskType, passageTaskType)
	}
	compatibleRequests := compatible.ChatRequests()
	if len(compatibleRequests) != 1 || compatibleRequests[0]["model"] != "budget-answer-model" || compatibleRequests[0]["temperature"] != 0.4 || compatibleRequests[0]["max_tokens"] != float64(520) {
		t.Fatalf("compatible query request = %+v", compatibleRequests)
	}
	if _, ok := compatibleRequests[0]["tools"]; ok {
		t.Fatalf("rewrite tools leaked to query profile: %+v", compatibleRequests[0])
	}
}

func TestBuildModelsRejectsUnsupportedProvider(t *testing.T) {
	_, _, _, _, _, _, err := BuildModels(context.Background(), &config.Config{
		RewriteProvider: "unsupported", RewriteModel: "model", GenerateModel: "model",
		EmbedModel: "embed", EmbedDim: 3,
	})
	if err == nil || !strings.Contains(err.Error(), "unsupported model provider") {
		t.Fatalf("BuildModels() error = %v, want unsupported-provider error", err)
	}
}

func TestBuildModelsRejectsInvalidTemperature(t *testing.T) {
	_, _, _, _, _, _, err := BuildModels(context.Background(), &config.Config{
		ChatModel: "chat-model", EmbedModel: "embed-model", EmbedDim: 3,
		RewriteTemperature: math.NaN(),
	})
	if err == nil || !strings.Contains(err.Error(), "temperatures must be finite numbers") {
		t.Fatalf("BuildModels() error = %v, want invalid temperature error", err)
	}
}
