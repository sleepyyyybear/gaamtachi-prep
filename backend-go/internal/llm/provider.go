package llm

import (
	"fmt"
	"strings"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/core/api"
	"github.com/firebase/genkit/go/genkit"
	"github.com/firebase/genkit/go/plugins/compat_oai"
	"github.com/firebase/genkit/go/plugins/googlegenai"
	"github.com/openai/openai-go/option"

	"github.com/gaamtachi/advisor/internal/config"
)

type providerStrategy interface {
	name() string
	pluginKey(operation string) string
	newPlugin(operation string, c *config.Config) api.Plugin
	modelName(operation, model string) string
	newEmbedder(g *genkit.Genkit, plugin api.Plugin, model string, options *ai.EmbedderOptions) (ai.Embedder, error)
	generationConfig(temperature float64, maxTokens int) map[string]any
	embeddingOptions(kind, mode, taskType string, dimensions int, sendDimensions bool) map[string]any
}

type providerRegistry struct {
	strategies map[string]providerStrategy
}

func newProviderRegistry() *providerRegistry {
	return &providerRegistry{strategies: map[string]providerStrategy{
		"openai":   openAIStrategy{},
		"googleai": googleAIStrategy{},
	}}
}

func (r *providerRegistry) strategy(name string) (providerStrategy, error) {
	s, ok := r.strategies[name]
	if !ok {
		return nil, fmt.Errorf("unsupported model provider %q", name)
	}
	return s, nil
}

type openAIStrategy struct{}

func (openAIStrategy) name() string { return "openai" }

func (openAIStrategy) pluginKey(operation string) string { return operation }

func (openAIStrategy) newPlugin(operation string, c *config.Config) api.Plugin {
	if operation == "embed" {
		return &compat_oai.OpenAICompatible{Provider: operation, APIKey: c.EmbedAPIKey, BaseURL: c.EmbedBaseURL}
	}
	plugin := &compat_oai.OpenAICompatible{Provider: operation, APIKey: c.ChatAPIKey, BaseURL: c.ChatBaseURL}
	if c.LogRawModelOutput {
		plugin.Opts = []option.RequestOption{option.WithHTTPClient(newResponseCaptureHTTPClient())}
	}
	return plugin
}

func (openAIStrategy) modelName(operation, model string) string {
	if strings.HasPrefix(model, operation+"/") {
		return model
	}
	return operation + "/" + model
}

func (openAIStrategy) newEmbedder(_ *genkit.Genkit, plugin api.Plugin, model string, options *ai.EmbedderOptions) (ai.Embedder, error) {
	compatible, ok := plugin.(*compat_oai.OpenAICompatible)
	if !ok {
		return nil, fmt.Errorf("openai embedder received plugin %T", plugin)
	}
	model = strings.TrimPrefix(model, "embed/")
	return compatible.NewEmbedder(model, options), nil
}

func (openAIStrategy) generationConfig(temperature float64, maxTokens int) map[string]any {
	return map[string]any{"temperature": temperature, "max_tokens": maxTokens}
}

func (openAIStrategy) embeddingOptions(kind, mode, _ string, dimensions int, sendDimensions bool) map[string]any {
	options := map[string]any{}
	if sendDimensions {
		options["dimensions"] = dimensions
	}
	if mode == "field" {
		options["extra"] = map[string]any{"input_type": kind, "truncate": "END"}
	}
	return options
}

type googleAIStrategy struct{}

func (googleAIStrategy) name() string { return "googleai" }

func (googleAIStrategy) pluginKey(string) string { return "googleai" }

func (googleAIStrategy) newPlugin(_ string, c *config.Config) api.Plugin {
	plugin := &googlegenai.GoogleAI{APIKey: c.GeminiAPIKey, BaseURL: c.GeminiBaseURL}
	if c.LogRawModelOutput {
		plugin.HTTPClient = newResponseCaptureHTTPClient()
	}
	return plugin
}

func (googleAIStrategy) modelName(_ string, model string) string {
	if strings.HasPrefix(model, "googleai/") {
		return model
	}
	return "googleai/" + model
}

func (googleAIStrategy) newEmbedder(g *genkit.Genkit, plugin api.Plugin, model string, options *ai.EmbedderOptions) (ai.Embedder, error) {
	google, ok := plugin.(*googlegenai.GoogleAI)
	if !ok {
		return nil, fmt.Errorf("googleai embedder received plugin %T", plugin)
	}
	return google.DefineEmbedder(g, model, options)
}

func (googleAIStrategy) generationConfig(temperature float64, maxTokens int) map[string]any {
	return map[string]any{"temperature": temperature, "maxOutputTokens": maxTokens}
}

func (googleAIStrategy) embeddingOptions(_, _, taskType string, dimensions int, sendDimensions bool) map[string]any {
	options := map[string]any{}
	if sendDimensions {
		options["outputDimensionality"] = dimensions
	}
	if taskType != "" {
		options["taskType"] = taskType
	}
	return options
}
