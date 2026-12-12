package llm

import (
	"context"
	"errors"
	"fmt"
	"math"
	"strings"
	"testing"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"
	"google.golang.org/genai"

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
	rewriteConfig := generationOptions(t, rewriteProfile.config)
	queryConfig := generationOptions(t, queryProfile.config)
	if rewriteConfig["max_tokens"] != 250 || queryConfig["max_tokens"] != 700 {
		t.Fatalf("legacy generation settings = %+v, %+v", rewriteConfig, queryConfig)
	}
	if _, ok := chatModel.generationProfiles["progress"]; ok {
		t.Fatal("progress-only generation profile should not be configured")
	}
	if _, ok := chatModel.generationProfiles["rerank"]; ok {
		t.Fatal("rerank profile should be disabled when RERANK_PROVIDER is unset")
	}
}

func TestBuildModelsConfiguresGoogleDecisionRerankerWithoutGenkitProfile(t *testing.T) {
	cfg := &config.Config{
		ChatModel: "legacy-chat", EmbedModel: "legacy-embed", EmbedDim: 3,
		GeminiAPIKey: "test-key", GeminiBaseURL: "https://decisions.example",
		RerankProvider: "google_decisions", RerankModel: "gemini-decision-1", RerankMaxCandidates: 12,
	}
	_, chatModel, _, _, _, rerankService, err := BuildModels(context.Background(), cfg)
	if err != nil {
		t.Fatalf("BuildModels() error = %v", err)
	}
	decisionReranker, ok := rerankService.(*DecisionReranker)
	if !ok {
		t.Fatalf("reranker type = %T, want *DecisionReranker", rerankService)
	}
	if decisionReranker.apiKey != "test-key" || decisionReranker.modelName != "gemini-decision-1" || decisionReranker.maxCandidates != 12 || decisionReranker.baseURL != "https://decisions.example" {
		t.Fatalf("Decision 1 configuration = %+v", decisionReranker)
	}
	if _, ok := chatModel.generationProfiles["rerank"]; ok {
		t.Fatal("Decision 1 reranker must not register a Genkit chat profile")
	}
}

func TestBuildAdvisorClassifierIsIndependentAndOptional(t *testing.T) {
	classifier, err := BuildAdvisorClassifier(&config.Config{})
	if err != nil {
		t.Fatalf("BuildAdvisorClassifier() disabled: %v", err)
	}
	if classifier != nil {
		t.Fatalf("disabled classifier = %T, want nil", classifier)
	}

	classifier, err = BuildAdvisorClassifier(&config.Config{
		AdvisorRouterProvider: "google_decisions", AdvisorRouterModel: "gemini-decision-1",
		GeminiAPIKey: "test-key", GeminiBaseURL: "https://decisions.example",
	})
	if err != nil {
		t.Fatalf("BuildAdvisorClassifier() enabled: %v", err)
	}
	decisionClassifier, ok := classifier.(*DecisionClassifier)
	if !ok {
		t.Fatalf("classifier type = %T, want *DecisionClassifier", classifier)
	}
	if decisionClassifier.apiKey != "test-key" || decisionClassifier.modelName != "gemini-decision-1" || decisionClassifier.baseURL != "https://decisions.example" {
		t.Fatalf("Decision 1 classifier configuration = %+v", decisionClassifier)
	}
}

func TestBuildAdvisorClassifierRejectsInvalidSettings(t *testing.T) {
	for _, test := range []struct {
		name string
		cfg  config.Config
		want string
	}{
		{name: "unsupported provider", cfg: config.Config{AdvisorRouterProvider: "openai"}, want: "ADVISOR_ROUTER_PROVIDER must be empty or google_decisions"},
		{name: "unsupported model", cfg: config.Config{AdvisorRouterProvider: "google_decisions", AdvisorRouterModel: "gemini-flash"}, want: "ADVISOR_ROUTER_MODEL must be gemini-decision-1"},
		{name: "missing key", cfg: config.Config{AdvisorRouterProvider: "google_decisions", AdvisorRouterModel: "gemini-decision-1"}, want: "GEMINI_API_KEY is required"},
	} {
		t.Run(test.name, func(t *testing.T) {
			_, err := BuildAdvisorClassifier(&test.cfg)
			if err == nil || !strings.Contains(err.Error(), test.want) {
				t.Fatalf("BuildAdvisorClassifier() error = %v, want %q", err, test.want)
			}
		})
	}
}

func TestBuildModelsRejectsInvalidDecisionRerankerSettings(t *testing.T) {
	for _, test := range []struct {
		name string
		cfg  config.Config
		want string
	}{
		{name: "prompt provider removed", cfg: config.Config{RerankProvider: "openai", RerankModel: "model"}, want: "RERANK_PROVIDER must be empty or google_decisions"},
		{name: "model required", cfg: config.Config{RerankProvider: "google_decisions", GeminiAPIKey: "key"}, want: "RERANK_MODEL must be gemini-decision-1"},
		{name: "Gemini key required", cfg: config.Config{RerankProvider: "google_decisions", RerankModel: "gemini-decision-1"}, want: "GEMINI_API_KEY is required"},
	} {
		t.Run(test.name, func(t *testing.T) {
			test.cfg.ChatModel = "chat-model"
			test.cfg.EmbedModel = "embed-model"
			test.cfg.EmbedDim = 3
			_, _, _, _, _, _, err := BuildModels(context.Background(), &test.cfg)
			if err == nil || !strings.Contains(err.Error(), test.want) {
				t.Fatalf("BuildModels() error = %v, want %q", err, test.want)
			}
		})
	}
}

func TestGemini35FlashLiteUsesConfiguredThinkingWithoutSamplingOverrides(t *testing.T) {
	ctx := context.Background()
	gemini := testkit.NewGeminiStub(t, nil,
		`{"standalone":"persistent headache","queries":[],"keywords":"headache care","kind":"SYMPTOM"}`,
		`{"analysis":[{"question":"What is asked?","solution":"A PrEP question."}],"answer":"Follow the clinical guidance.","used":[1]}`)
	_, _, queryService, rewriteService, _, _, err := BuildModels(ctx, &config.Config{
		RewriteProvider: "googleai", RewriteModel: "googleai/gemini-3.5-flash-lite",
		RewriteThinkingLevel: "low",
		GenerateProvider:     "googleai", GenerateModel: "googleai/gemini-3.5-flash-lite",
		GenerateThinkingLevel: "high",
		GenerateTemperature:   0.2, GenerateMaxTokens: 700,
		GeminiAPIKey: "test-key", GeminiBaseURL: gemini.BaseURL(),
		EmbedProvider: "googleai", EmbedModel: "gemini-embedding-001", EmbedDim: 3,
	})
	if err != nil {
		t.Fatalf("BuildModels() error = %v", err)
	}
	if _, err := rewriteService.Rewrite(ctx, "headache", "en"); err != nil {
		t.Fatalf("Rewrite() error = %v", err)
	}
	if _, err := queryService.Generate(ctx, advisor.GenInput{Question: "headache", Language: "en"}); err != nil {
		t.Fatalf("Generate() error = %v", err)
	}

	requests := gemini.Requests()
	if len(requests) != 2 {
		t.Fatalf("Gemini generation requests = %d, want rewrite and generate", len(requests))
	}
	for i, wantLevel := range []genai.ThinkingLevel{genai.ThinkingLevelLow, genai.ThinkingLevelHigh} {
		if !strings.Contains(requests[i].Path, "gemini-3.5-flash-lite:generateContent") {
			t.Fatalf("Gemini request %d path = %q", i, requests[i].Path)
		}
		generationConfig, _ := requests[i].Body["generationConfig"].(map[string]any)
		thinkingConfig, ok := generationConfig["thinkingConfig"].(map[string]any)
		if !ok || thinkingConfig["thinkingLevel"] != string(wantLevel) {
			t.Fatalf("request %d thinking config = %+v, want %s", i, generationConfig["thinkingConfig"], wantLevel)
		}
		for _, key := range []string{"temperature", "topP", "topK"} {
			if _, ok := generationConfig[key]; ok {
				t.Errorf("request %d unexpectedly sets %q: %+v", i, key, generationConfig)
			}
		}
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
		`{"standalone":"persistent headache","queries":[],"keywords":"headache care","kind":"OTHER"}`)
	compatible := testkit.NewOpenAIStub(t, nil, `{"analysis":[{"question":"What is asked?","solution":"A PrEP question."}],"answer":"Follow the clinical guidance.","used":[1]}`)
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
	answer := advisor.Advice{}
	answerResult, err := chatModel.Generate(ctx, GenerateRequest{
		Profile: queryProfileName, System: "answer system", Prompt: "answer prompt", Output: &answer,
	})
	if err != nil {
		t.Fatalf("ChatModel.Generate(query): %v", err)
	}
	if !answerResult.HasOutput || len(answer.Analysis) != 1 || answer.Analysis[0].Question != "What is asked?" || answer.Analysis[0].Solution != "A PrEP question." || answer.Answer != "Follow the clinical guidance." || len(answer.Used) != 1 || answer.Used[0] != 1 {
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
	if !ok || generationConfig["maxOutputTokens"] != float64(140) {
		t.Fatalf("Gemini rewrite config = %+v", geminiGeneration["generationConfig"])
	}
	thinkingConfig, ok := generationConfig["thinkingConfig"].(map[string]any)
	if !ok || thinkingConfig["thinkingLevel"] != string(genai.ThinkingLevelMedium) {
		t.Fatalf("Gemini rewrite thinking config = %+v", generationConfig["thinkingConfig"])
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

func TestChatModelRawOutputDiagnosticsAreOptIn(t *testing.T) {
	const rawOutput = `{"answer":"malformed model output"`
	for _, enabled := range []bool{false, true} {
		name := "disabled"
		if enabled {
			name = "enabled"
		}
		t.Run(name, func(t *testing.T) {
			stub := testkit.NewOpenAIStub(t, nil, rawOutput)
			_, chatModel, _, _, _, _, err := BuildModels(context.Background(), &config.Config{
				ChatBaseURL: stub.BaseURL(), ChatAPIKey: "chat-key", ChatModel: "answer-model",
				EmbedBaseURL: stub.BaseURL(), EmbedAPIKey: "embed-key", EmbedModel: "embed-model", EmbedDim: 3,
				LogRawModelOutput: enabled,
			})
			if err != nil {
				t.Fatalf("BuildModels(): %v", err)
			}
			_, err = chatModel.Generate(context.Background(), GenerateRequest{
				Profile: queryProfileName, System: "system", Prompt: "prompt", Output: &advisor.Advice{},
			})
			if err == nil {
				t.Fatal("Generate() error = nil, want malformed structured output error")
			}
			var diagnostics interface {
				GenerationBoundary() string
				GenerationLogAttrs() []any
			}
			if !errors.As(err, &diagnostics) {
				t.Fatalf("Generate() error %T does not expose generation diagnostics", err)
			}
			if diagnostics.GenerationBoundary() != "model_call" {
				t.Fatalf("generation boundary = %q", diagnostics.GenerationBoundary())
			}
			attrs := diagnostics.GenerationLogAttrs()
			loggedAttrs := fmt.Sprint(attrs)
			if enabled && (!strings.Contains(loggedAttrs, "raw_provider_response") || !strings.Contains(loggedAttrs, "malformed model output")) {
				t.Fatalf("raw provider response missing malformed output; attrs=%v", attrs)
			}
			if !enabled && strings.Contains(loggedAttrs, "raw_provider_response") {
				t.Fatalf("raw provider response must be absent when flag is disabled: %v", attrs)
			}
			if enabled && (!strings.Contains(loggedAttrs, "provider_http_status 200") || !strings.Contains(loggedAttrs, "provider_response_bytes")) {
				t.Fatalf("provider response metadata missing: %v", attrs)
			}
			if !enabled && strings.Contains(loggedAttrs, "provider_http_status") {
				t.Fatalf("provider response metadata must be absent when flag is disabled: %v", attrs)
			}
		})
	}
}

func TestGoogleModelFailureCapturesRawProviderResponseWhenEnabled(t *testing.T) {
	const rawOutput = `{"answer":"malformed generated text"`
	gemini := testkit.NewGeminiStub(t, nil, rawOutput)
	_, chatModel, _, _, _, _, err := BuildModels(context.Background(), &config.Config{
		RewriteProvider: "googleai", RewriteModel: "gemini-test",
		GenerateProvider: "googleai", GenerateModel: "gemini-test",
		GeminiAPIKey: "test-key", GeminiBaseURL: gemini.BaseURL(),
		EmbedProvider: "googleai", EmbedModel: "embedding-test", EmbedDim: 3,
		LogRawModelOutput: true,
	})
	if err != nil {
		t.Fatalf("BuildModels(): %v", err)
	}
	_, err = chatModel.Generate(context.Background(), GenerateRequest{
		Profile: queryProfileName, System: "system", Prompt: "prompt", Output: &advisor.Advice{},
	})
	if err == nil {
		t.Fatal("Generate() error = nil, want malformed structured output error")
	}
	var diagnostics interface {
		GenerationLogAttrs() []any
	}
	if !errors.As(err, &diagnostics) {
		t.Fatalf("Generate() error %T does not expose generation diagnostics", err)
	}
	attrs := fmt.Sprint(diagnostics.GenerationLogAttrs())
	if !strings.Contains(attrs, "raw_provider_response") || !strings.Contains(attrs, "malformed generated text") {
		t.Fatalf("Google provider response not captured: %s", attrs)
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

func generationOptions(t *testing.T, config any) map[string]any {
	t.Helper()
	options, ok := config.(map[string]any)
	if !ok {
		t.Fatalf("generation config type = %T, want map[string]any", config)
	}
	return options
}
