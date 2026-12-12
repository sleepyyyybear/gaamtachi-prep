package llm

import (
	"context"
	"fmt"
	"math"
	"strings"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/core/api"
	"github.com/firebase/genkit/go/genkit"
	"google.golang.org/genai"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
)

// BuildModels resolves operation settings, registers only the selected providers, and composes
// the typed model services used by the advisor and corpus loader.
func BuildModels(ctx context.Context, c *config.Config) (*genkit.Genkit, *ChatModel, *QueryService, *RewriteService, *EmbedService, advisor.Reranker, error) {
	if c == nil {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("model configuration is nil")
	}
	registry := newProviderRegistry()
	pluginsByKey := make(map[string]api.Plugin)
	var plugins []api.Plugin
	pluginFor := func(provider, operation string) (providerStrategy, api.Plugin, error) {
		strategy, err := registry.strategy(provider)
		if err != nil {
			return nil, nil, err
		}
		key := strategy.pluginKey(operation)
		plugin, ok := pluginsByKey[key]
		if !ok {
			plugin = strategy.newPlugin(key, c)
			pluginsByKey[key] = plugin
			plugins = append(plugins, plugin)
		}
		return strategy, plugin, nil
	}

	rewriteProvider := defaultString(c.RewriteProvider, "openai")
	rewriteModel := defaultString(c.RewriteModel, c.ChatModel)
	generateProvider := defaultString(c.GenerateProvider, "openai")
	generateModel := defaultString(c.GenerateModel, c.ChatModel)
	embedProvider := defaultString(c.EmbedProvider, "openai")
	embedModel := c.EmbedModel
	rerankProvider := strings.TrimSpace(c.RerankProvider)
	rerankModel := strings.TrimSpace(c.RerankModel)
	rerankMaxCandidates := defaultInt(c.RerankMaxCandidates, 30)
	if rewriteModel == "" || generateModel == "" || embedModel == "" {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite, generate and embedding model names are required")
	}
	if rerankProvider != "" {
		if rerankProvider != "google_decisions" {
			return nil, nil, nil, nil, nil, nil, fmt.Errorf("RERANK_PROVIDER must be empty or google_decisions")
		}
		if rerankModel != "gemini-decision-1" {
			return nil, nil, nil, nil, nil, nil, fmt.Errorf("RERANK_MODEL must be gemini-decision-1 when RERANK_PROVIDER=google_decisions")
		}
		if strings.TrimSpace(c.GeminiAPIKey) == "" {
			return nil, nil, nil, nil, nil, nil, fmt.Errorf("GEMINI_API_KEY is required when RERANK_PROVIDER=google_decisions")
		}
		if rerankMaxCandidates < 1 {
			return nil, nil, nil, nil, nil, nil, fmt.Errorf("RERANK_MAX_CANDIDATES must be positive")
		}
	}
	if c.EmbedDim <= 0 {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("EMBED_DIM must be positive")
	}
	rewriteMaxTokens := defaultInt(c.RewriteMaxTokens, 250)
	generateMaxTokens := defaultInt(c.GenerateMaxTokens, 700)
	generateTemperature := c.GenerateTemperature
	if c.GenerateProvider == "" && c.GenerateModel == "" && generateTemperature == 0 {
		generateTemperature = 0.2
	}
	if rewriteMaxTokens < 1 || generateMaxTokens < 1 {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite and generation max tokens must be positive")
	}
	if !validTemperature(c.RewriteTemperature) || !validTemperature(generateTemperature) {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite and generation temperatures must be finite numbers from 0 to 2")
	}

	rewriteStrategy, _, err := pluginFor(rewriteProvider, "chat")
	if err != nil {
		return nil, nil, nil, nil, nil, nil, err
	}
	generateStrategy, _, err := pluginFor(generateProvider, "chat")
	if err != nil {
		return nil, nil, nil, nil, nil, nil, err
	}
	embedStrategy, embedPlugin, err := pluginFor(embedProvider, "embed")
	if err != nil {
		return nil, nil, nil, nil, nil, nil, err
	}
	g := genkit.Init(ctx, genkit.WithPlugins(plugins...))

	embedOpts := &ai.EmbedderOptions{Label: embedModel, Dimensions: c.EmbedDim}
	mode := c.EmbedInputTypeMode
	if mode == "" {
		mode = "field"
		if embedProvider == "googleai" {
			mode = "none"
		}
	}
	queryModel, passageModel := embedModel, embedModel
	if embedProvider == "openai" && mode == "suffix" {
		queryModel += "-query"
		passageModel += "-passage"
	}
	query, err := embedStrategy.newEmbedder(g, embedPlugin, queryModel, embedOpts)
	if err != nil {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("create query embedder: %w", err)
	}
	passage := query
	if passageModel != queryModel {
		passage, err = embedStrategy.newEmbedder(g, embedPlugin, passageModel, embedOpts)
		if err != nil {
			return nil, nil, nil, nil, nil, nil, fmt.Errorf("create passage embedder: %w", err)
		}
	}
	rewriteProfile := generationProfile{
		provider:  rewriteProvider,
		modelName: rewriteStrategy.modelName("chat", rewriteModel),
		config:    generationConfigForModel(rewriteStrategy, rewriteProvider, c.RewriteThinkingLevel, c.RewriteTemperature, rewriteMaxTokens),
	}
	queryProfile := generationProfile{
		provider:  generateProvider,
		modelName: generateStrategy.modelName("chat", generateModel),
		config:    generationConfigForModel(generateStrategy, generateProvider, c.GenerateThinkingLevel, generateTemperature, generateMaxTokens),
	}
	generationProfiles := map[string]generationProfile{
		rewriteProfileName: rewriteProfile,
		queryProfileName:   queryProfile,
	}
	chatModel := &ChatModel{
		g:                  g,
		generationProfiles: generationProfiles,
		logRawModelOutput:  c.LogRawModelOutput,
		embeddingProfiles: map[string]embeddingProfile{
			embeddingProfileName: {
				provider: embedProvider, query: query, passage: passage, mode: mode,
				dim: c.EmbedDim, sendDims: c.EmbedSendDimensions,
				queryTaskType: c.EmbedQueryTaskType, passageTaskType: c.EmbedPassageTaskType,
				optionsFor: embedStrategy.embeddingOptions,
			},
		},
	}

	var rerankService advisor.Reranker
	if rerankProvider != "" {
		rerankService = &DecisionReranker{
			apiKey: strings.TrimSpace(c.GeminiAPIKey), modelName: rerankModel, baseURL: c.GeminiBaseURL,
			maxCandidates: rerankMaxCandidates, timeout: decisionTimeout,
		}
	}
	return g, chatModel, &QueryService{model: chatModel}, &RewriteService{model: chatModel}, &EmbedService{model: chatModel, dim: c.EmbedDim}, rerankService, nil
}

func BuildAdvisorClassifier(c *config.Config) (advisor.Classifier, error) {
	if c == nil {
		return nil, fmt.Errorf("advisor classifier configuration is nil")
	}
	provider := strings.TrimSpace(c.AdvisorRouterProvider)
	if provider == "" {
		return nil, nil
	}
	if provider != "google_decisions" {
		return nil, fmt.Errorf("ADVISOR_ROUTER_PROVIDER must be empty or google_decisions")
	}
	model := strings.TrimSpace(c.AdvisorRouterModel)
	if model != "gemini-decision-1" {
		return nil, fmt.Errorf("ADVISOR_ROUTER_MODEL must be gemini-decision-1 when ADVISOR_ROUTER_PROVIDER=google_decisions")
	}
	apiKey := strings.TrimSpace(c.GeminiAPIKey)
	if apiKey == "" {
		return nil, fmt.Errorf("GEMINI_API_KEY is required when ADVISOR_ROUTER_PROVIDER=google_decisions")
	}
	return &DecisionClassifier{apiKey: apiKey, modelName: model, baseURL: c.GeminiBaseURL, timeout: decisionTimeout}, nil
}

func generationConfigForModel(strategy providerStrategy, provider, thinkingLevel string, temperature float64, maxTokens int) any {
	if provider == "googleai" {
		return &genai.GenerateContentConfig{
			MaxOutputTokens: int32(maxTokens),
			ThinkingConfig: &genai.ThinkingConfig{
				ThinkingLevel: genai.ThinkingLevel(strings.ToUpper(defaultString(thinkingLevel, "medium"))),
			},
		}
	}
	return strategy.generationConfig(temperature, maxTokens)
}

func defaultString(value, fallback string) string {
	if strings.TrimSpace(value) == "" {
		return fallback
	}
	return strings.TrimSpace(value)
}

func defaultInt(value, fallback int) int {
	if value == 0 {
		return fallback
	}
	return value
}

func validTemperature(temperature float64) bool {
	return !math.IsNaN(temperature) && !math.IsInf(temperature, 0) && temperature >= 0 && temperature <= 2
}
