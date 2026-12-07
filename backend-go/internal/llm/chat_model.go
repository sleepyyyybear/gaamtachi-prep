// Package llm provides the Genkit model boundary and typed operation services.
//
// No trace exporter is configured. Do not add a telemetry plugin without redacting the question
// and passages.
package llm

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"
)

const (
	rewriteProfileName   = "rewrite"
	queryProfileName     = "query"
	rerankProfileName    = "rerank"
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

// RerankRequest contains the prompt for the named rerank profile.
type RerankRequest struct {
	System string
	Prompt string
}

// RerankRanking is one candidate index and its bounded relevance score.
type RerankRanking struct {
	Index int     `json:"index"`
	Score float64 `json:"score"`
}

// RerankOutput is the structured model response for reranking.
type RerankOutput struct {
	Ranking   []int              `json:"ranking"`
	Scores    map[string]float64 `json:"scores"`
	Reasoning string             `json:"reasoning"`
}

func (o *RerankOutput) UnmarshalJSON(data []byte) error {
	var object map[string]json.RawMessage
	if err := json.Unmarshal(data, &object); err != nil {
		return err
	}
	rawRanking, hasRanking := object["ranking"]
	rawScores, hasScores := object["scores"]
	rawReasoning, hasReasoning := object["reasoning"]
	if !hasRanking || !hasScores || !hasReasoning || len(object) != 3 {
		return fmt.Errorf("rerank output must contain only ranking, scores, and reasoning")
	}
	var ranking []int
	if err := json.Unmarshal(rawRanking, &ranking); err != nil {
		return fmt.Errorf("rerank ranking must be an array of passage IDs: %w", err)
	}
	if ranking == nil {
		return fmt.Errorf("rerank ranking must not be null")
	}
	if len(ranking) == 0 {
		return fmt.Errorf("rerank ranking must not be empty")
	}
	var rawScoreMap map[string]json.RawMessage
	if err := json.Unmarshal(rawScores, &rawScoreMap); err != nil {
		return fmt.Errorf("rerank scores must be an object: %w", err)
	}
	if rawScoreMap == nil {
		return fmt.Errorf("rerank scores must not be null")
	}
	if len(rawScoreMap) == 0 {
		return fmt.Errorf("rerank scores must not be empty")
	}
	scores := make(map[string]float64, len(rawScoreMap))
	for id, rawScore := range rawScoreMap {
		var score *float64
		if err := json.Unmarshal(rawScore, &score); err != nil {
			return fmt.Errorf("invalid rerank score for passage %q: %w", id, err)
		}
		if score == nil {
			return fmt.Errorf("rerank score for passage %q must be a number", id)
		}
		scores[id] = *score
	}
	var reasoning *string
	if err := json.Unmarshal(rawReasoning, &reasoning); err != nil {
		return fmt.Errorf("rerank reasoning must be a string: %w", err)
	}
	if reasoning == nil || strings.TrimSpace(*reasoning) == "" {
		return fmt.Errorf("rerank reasoning must not be empty")
	}
	o.Ranking = ranking
	o.Scores = scores
	o.Reasoning = *reasoning
	return nil
}

// RerankResult reports whether the model returned a structured ranking.
type RerankResult struct {
	HasOutput bool
	Rankings  []RerankRanking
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

// Rerank is the placeholder for dedicated reranker integration.
func (m *ChatModel) Rerank(ctx context.Context, request RerankRequest) (RerankResult, error) {
	// TODO: Implement this with a dedicated reranker model.
	return RerankResult{}, fmt.Errorf("reranking is not implemented")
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
