package llm

import (
	"context"
	"fmt"
	"math"
	"strings"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/core/api"
	"github.com/firebase/genkit/go/genkit"

	"github.com/gaamtachi/advisor/internal/config"
)

// BuildModels resolves operation settings, registers only the selected providers, and composes
// the typed model services used by the advisor and corpus loader.
func BuildModels(ctx context.Context, c *config.Config) (*genkit.Genkit, *ChatModel, *QueryService, *RewriteService, *EmbedService, *RerankService, error) {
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
	rerankMaxCandidates := defaultInt(c.RerankMaxCandidates, 20)
	if rewriteModel == "" || generateModel == "" || embedModel == "" {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite, generate and embedding model names are required")
	}
	if rerankProvider != "" && rerankModel == "" {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rerank model name is required when a rerank provider is selected")
	}
	if rerankProvider != "" && rerankMaxCandidates < 1 {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rerank candidate limit must be positive")
	}
	if c.EmbedDim <= 0 {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("EMBED_DIM must be positive")
	}
	rewriteMaxTokens := defaultInt(c.RewriteMaxTokens, 250)
	generateMaxTokens := defaultInt(c.GenerateMaxTokens, 700)
	rerankMaxTokens := defaultInt(c.RerankMaxTokens, 256)
	generateTemperature := c.GenerateTemperature
	if c.GenerateProvider == "" && c.GenerateModel == "" && generateTemperature == 0 {
		generateTemperature = 0.2
	}
	if rewriteMaxTokens < 1 || generateMaxTokens < 1 || rerankMaxTokens < 1 {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite, generation and rerank max tokens must be positive")
	}
	if !validTemperature(c.RewriteTemperature) || !validTemperature(generateTemperature) || !validTemperature(c.RerankTemperature) {
		return nil, nil, nil, nil, nil, nil, fmt.Errorf("rewrite, generation and rerank temperatures must be finite numbers from 0 to 2")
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
	var rerankStrategy providerStrategy
	if rerankProvider != "" {
		rerankStrategy, _, err = pluginFor(rerankProvider, "chat")
		if err != nil {
			return nil, nil, nil, nil, nil, nil, err
		}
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
		modelName: rewriteStrategy.modelName("chat", rewriteModel),
		config:    rewriteStrategy.generationConfig(c.RewriteTemperature, rewriteMaxTokens),
	}
	queryProfile := generationProfile{
		modelName: generateStrategy.modelName("chat", generateModel),
		config:    generateStrategy.generationConfig(generateTemperature, generateMaxTokens),
	}
	generationProfiles := map[string]generationProfile{
		rewriteProfileName: rewriteProfile,
		queryProfileName:   queryProfile,
	}
	if rerankStrategy != nil {
		generationProfiles[rerankProfileName] = generationProfile{
			modelName: rerankStrategy.modelName("chat", rerankModel),
			config:    rerankStrategy.generationConfig(c.RerankTemperature, rerankMaxTokens),
		}
	}
	chatModel := &ChatModel{
		g:                  g,
		generationProfiles: generationProfiles,
		embeddingProfiles: map[string]embeddingProfile{
			embeddingProfileName: {
				provider: embedProvider, query: query, passage: passage, mode: mode,
				dim: c.EmbedDim, sendDims: c.EmbedSendDimensions,
				queryTaskType: c.EmbedQueryTaskType, passageTaskType: c.EmbedPassageTaskType,
				optionsFor: embedStrategy.embeddingOptions,
			},
		},
	}

	var rerankService *RerankService
	if rerankProvider != "" {
		rerankService = &RerankService{model: chatModel, maxCandidates: rerankMaxCandidates}
	}
	return g, chatModel, &QueryService{model: chatModel}, &RewriteService{model: chatModel}, &EmbedService{model: chatModel, dim: c.EmbedDim}, rerankService, nil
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
