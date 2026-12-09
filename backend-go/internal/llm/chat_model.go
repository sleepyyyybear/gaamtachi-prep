// Package llm provides the Genkit model boundary and typed operation services.
//
// No trace exporter is configured. Do not add a telemetry plugin without redacting the question
// and passages.
package llm

import (
	"context"
	"fmt"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"
)

const (
	rewriteProfileName   = "rewrite"
	queryProfileName     = "query"
	embeddingProfileName = "embedding"
	queryEmbeddingRole   = "query"
	passageEmbeddingRole = "passage"
)

// GenerateRequest contains the prompt-specific inputs for a named generation profile.
type GenerateRequest struct {
	Profile string
	System  string
	Prompt  string
	Output  any
	Tools   []ai.ToolRef
}

// GenerateResult reports whether the model returned structured output.
type GenerateResult struct {
	HasOutput bool
}

// EmbedRequest identifies the embedding profile, role, and input texts.
type EmbedRequest struct {
	Profile string
	Role    string
	Texts   []string
}

// EmbedResult contains the embeddings returned for the requested texts.
type EmbedResult struct {
	Vectors [][]float32
}

type generationProfile struct {
	modelName string
	config    map[string]any
}

type embeddingProfile struct {
	provider        string
	query           ai.Embedder
	passage         ai.Embedder
	mode            string
	dim             int
	sendDims        bool
	queryTaskType   string
	passageTaskType string
	optionsFor      func(kind, mode, taskType string, dimensions int, sendDimensions bool) map[string]any
}

// ChatModel is the provider-facing execution boundary for generation and embeddings.
type ChatModel struct {
	g                  *genkit.Genkit
	generationProfiles map[string]generationProfile
	embeddingProfiles  map[string]embeddingProfile
}

// Generate executes a named generation profile and decodes its structured output into request.Output.
func (m *ChatModel) Generate(ctx context.Context, request GenerateRequest) (GenerateResult, error) {
	profile, ok := m.generationProfiles[request.Profile]
	if !ok {
		return GenerateResult{}, fmt.Errorf("unknown generation profile %q", request.Profile)
	}
	if request.Output == nil {
		return GenerateResult{}, fmt.Errorf("generation profile %q has no output contract", request.Profile)
	}
	options := []ai.GenerateOption{
		ai.WithModelName(profile.modelName),
		ai.WithSystem(request.System),
		ai.WithPrompt(request.Prompt),
		ai.WithConfig(profile.config),
		ai.WithOutputType(request.Output),
	}
	if len(request.Tools) > 0 {
		options = append(options, ai.WithTools(request.Tools...))
	}
	response, err := genkit.Generate(ctx, m.g, options...)
	if err != nil {
		return GenerateResult{}, err
	}
	if response == nil || response.Text() == "" {
		return GenerateResult{}, nil
	}
	if err := response.Output(request.Output); err != nil {
		return GenerateResult{}, err
	}
	return GenerateResult{HasOutput: true}, nil
}

// Embed executes a named embedding profile for query or passage texts.
func (m *ChatModel) Embed(ctx context.Context, request EmbedRequest) (EmbedResult, error) {
	profile, ok := m.embeddingProfiles[request.Profile]
	if !ok {
		return EmbedResult{}, fmt.Errorf("unknown embedding profile %q", request.Profile)
	}
	var embedder ai.Embedder
	taskType := profile.passageTaskType
	switch request.Role {
	case queryEmbeddingRole:
		embedder = profile.query
		taskType = profile.queryTaskType
	case passageEmbeddingRole:
		embedder = profile.passage
	default:
		return EmbedResult{}, fmt.Errorf("unknown embedding role %q", request.Role)
	}
	documents := make([]*ai.Document, len(request.Texts))
	for i, text := range request.Texts {
		documents[i] = ai.DocumentFromText(text, nil)
	}
	options := profile.optionsFor(request.Role, profile.mode, taskType, profile.dim, profile.sendDims)
	response, err := embedder.Embed(ctx, &ai.EmbedRequest{Input: documents, Options: options})
	if err != nil {
		return EmbedResult{}, err
	}
	if response == nil {
		return EmbedResult{}, fmt.Errorf("%s embedder returned an empty response", profile.provider)
	}
	vectors := make([][]float32, len(response.Embeddings))
	for i, embedding := range response.Embeddings {
		vectors[i] = embedding.Embedding
	}
	return EmbedResult{Vectors: vectors}, nil
}
