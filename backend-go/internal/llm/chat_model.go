// Package llm provides the Genkit model boundary and typed operation services.
//
// No trace exporter is configured. Do not add a telemetry plugin without redacting the question
// and passages.
package llm

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"unicode/utf8"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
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
	provider  string
	modelName string
	config    any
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
	logRawModelOutput  bool
}

const maxLoggedModelOutputBytes = 16 * 1024

type generationFailure struct {
	boundary                  string
	provider                  string
	model                     string
	cause                     error
	parserError               string
	parserOffset              int64
	hasParserOffset           bool
	outputBytes               int
	rawModelOutput            string
	rawOutputTruncated        bool
	providerHTTPStatus        int
	providerResponseBytes     int
	rawProviderResponse       string
	providerResponseTruncated bool
}

func (e *generationFailure) Error() string {
	return e.boundary + " failed"
}

func (e *generationFailure) Unwrap() error {
	return e.cause
}

func (e *generationFailure) GenerationBoundary() string {
	return e.boundary
}

func (e *generationFailure) RetryableGeneration() bool {
	if e.boundary != "model_call" {
		return false
	}
	if e.providerHTTPStatus == http.StatusTooManyRequests || e.providerHTTPStatus >= 500 && e.providerHTTPStatus < 600 {
		return true
	}
	switch status.Code(e.cause) {
	case codes.Unavailable, codes.ResourceExhausted:
		return true
	default:
		return false
	}
}

func (e *generationFailure) GenerationLogAttrs() []any {
	attrs := []any{"generation_boundary", e.boundary, "provider", e.provider, "model", e.model}
	if e.boundary == "structured_output_decode" {
		attrs = append(attrs, "output_bytes", e.outputBytes)
	}
	if e.parserError != "" {
		attrs = append(attrs, "parser_error", e.parserError)
		if e.hasParserOffset {
			attrs = append(attrs, "parser_offset", e.parserOffset)
		}
	}
	if e.providerHTTPStatus > 0 {
		attrs = append(attrs, "provider_http_status", e.providerHTTPStatus, "provider_response_bytes", e.providerResponseBytes,
			"provider_response_truncated", e.providerResponseTruncated)
	}
	if e.rawProviderResponse != "" {
		attrs = append(attrs, "raw_provider_response", e.rawProviderResponse)
	}
	if e.boundary == "structured_output_decode" {
		if e.rawModelOutput != "" {
			attrs = append(attrs, "raw_model_output", e.rawModelOutput, "raw_output_truncated", e.rawOutputTruncated)
		}
	}
	return attrs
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
	var capture *responseCapture
	if m.logRawModelOutput {
		ctx, capture = withResponseCapture(ctx)
	}
	response, err := genkit.Generate(ctx, m.g, options...)
	if err != nil {
		parserError, parserOffset, hasParserOffset := structuredOutputError(err)
		failure := &generationFailure{
			boundary: "model_call", provider: profile.provider, model: profile.modelName, cause: err,
		}
		if parserError != "json_decode_error" {
			failure.parserError, failure.parserOffset, failure.hasParserOffset = parserError, parserOffset, hasParserOffset
		}
		if capture != nil {
			captured := capture.snapshot()
			failure.providerHTTPStatus = captured.statusCode
			failure.providerResponseBytes = captured.bytesRead
			failure.rawProviderResponse = captured.body
			failure.providerResponseTruncated = captured.truncated
		}
		return GenerateResult{}, failure
	}
	if response == nil || response.Text() == "" {
		return GenerateResult{}, nil
	}
	output := response.Text()
	if err := response.Output(request.Output); err != nil {
		parserError, parserOffset, hasParserOffset := structuredOutputError(err)
		failure := &generationFailure{
			boundary: "structured_output_decode", provider: profile.provider, model: profile.modelName, cause: err,
			parserError: parserError, parserOffset: parserOffset, hasParserOffset: hasParserOffset,
			outputBytes: len(output),
		}
		if m.logRawModelOutput {
			failure.rawModelOutput, failure.rawOutputTruncated = truncateModelOutput(output, maxLoggedModelOutputBytes)
		}
		return GenerateResult{}, failure
	}
	return GenerateResult{HasOutput: true}, nil
}

func structuredOutputError(err error) (string, int64, bool) {
	var syntaxErr *json.SyntaxError
	if errors.As(err, &syntaxErr) {
		return "syntax_error", syntaxErr.Offset, true
	}
	var typeErr *json.UnmarshalTypeError
	if errors.As(err, &typeErr) {
		return "type_error", typeErr.Offset, typeErr.Offset > 0
	}
	return "json_decode_error", 0, false
}

func truncateModelOutput(output string, maxBytes int) (string, bool) {
	if len(output) <= maxBytes {
		return output, false
	}
	end := maxBytes
	for end > 0 && !utf8.RuneStart(output[end]) {
		end--
	}
	return strings.ToValidUTF8(output[:end], "�"), true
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
