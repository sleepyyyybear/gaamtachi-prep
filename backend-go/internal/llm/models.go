// Package llm is the Genkit layer: chat and embedding models behind Genkit's OpenAI-compatible
// plugin (one plugin instance per endpoint, so chat can be OpenRouter while embeddings are NVIDIA).
// Written against firebase/genkit v1 Go sources, not compiled here.
//
// Privacy: Genkit records inputs and outputs of flows and model calls in traces. No exporter is
// configured here and GENKIT_ENV=dev (the Dev UI trace store) is refused in production by
// config.Load. Do not add a telemetry plugin without redacting the question and passages.
package llm

import (
	"context"
	"errors"
	"fmt"
	"strings"

	"github.com/firebase/genkit/go/ai"
	"github.com/firebase/genkit/go/genkit"
	"github.com/firebase/genkit/go/plugins/compat_oai"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
)

const (
	chatProvider  = "chat"
	embedProvider = "embed"
)

// Models implements advisor.Embedder, advisor.Generator and advisor.Rewriter.
type Models struct {
	G *genkit.Genkit

	chatModel string
	embedMode string
	dim       int
	sendDims  bool
	query     ai.Embedder
	passage   ai.Embedder
}

func New(ctx context.Context, c *config.Config) (*Models, error) {
	chat := &compat_oai.OpenAICompatible{Provider: chatProvider, APIKey: c.ChatAPIKey, BaseURL: c.ChatBaseURL}
	emb := &compat_oai.OpenAICompatible{Provider: embedProvider, APIKey: c.EmbedAPIKey, BaseURL: c.EmbedBaseURL}
	g := genkit.Init(ctx, genkit.WithPlugins(chat, emb))

	m := &Models{G: g, chatModel: c.ChatModel, embedMode: c.EmbedInputTypeMode, dim: c.EmbedDim, sendDims: c.EmbedSendDimensions}
	opts := &ai.EmbedderOptions{Label: c.EmbedModel, Dimensions: c.EmbedDim}
	if c.EmbedInputTypeMode == "suffix" {
		m.query = emb.NewEmbedder(c.EmbedModel+"-query", opts)
		m.passage = emb.NewEmbedder(c.EmbedModel+"-passage", opts)
	} else {
		e := emb.NewEmbedder(c.EmbedModel, opts)
		m.query, m.passage = e, e
	}
	return m, nil
}

// embed asks for vectors. kind is "query" or "passage".
func (m *Models) embed(ctx context.Context, kind string, texts []string) ([][]float32, error) {
	docs := make([]*ai.Document, len(texts))
	for i, t := range texts {
		docs[i] = ai.DocumentFromText(t, nil)
	}
	cfg := map[string]any{}
	if m.sendDims {
		cfg["dimensions"] = m.dim
	}
	if m.embedMode == "field" {
		// NVIDIA's asymmetric models need input_type, and reject over-long input unless truncated.
		cfg["extra"] = map[string]any{"input_type": kind, "truncate": "END"}
	}
	e := m.passage
	if kind == "query" {
		e = m.query
	}
	resp, err := e.Embed(ctx, &ai.EmbedRequest{Input: docs, Options: cfg})
	if err != nil {
		return nil, err
	}
	if len(resp.Embeddings) != len(texts) {
		return nil, fmt.Errorf("embedder returned %d vectors for %d texts", len(resp.Embeddings), len(texts))
	}
	out := make([][]float32, len(texts))
	for i, e := range resp.Embeddings {
		if len(e.Embedding) != m.dim {
			return nil, fmt.Errorf("embedding has %d dimensions, EMBED_DIM is %d", len(e.Embedding), m.dim)
		}
		out[i] = e.Embedding
	}
	return out, nil
}

// EmbedQuery implements advisor.Embedder.
func (m *Models) EmbedQuery(ctx context.Context, text string) ([]float32, error) {
	v, err := m.embed(ctx, "query", []string{text})
	if err != nil {
		return nil, err
	}
	return v[0], nil
}

// EmbedPassages is used by the ingest command, in batches.
func (m *Models) EmbedPassages(ctx context.Context, texts []string) ([][]float32, error) {
	return m.embed(ctx, "passage", texts)
}

func (m *Models) modelName() string { return chatProvider + "/" + m.chatModel }

// Rewrite implements advisor.Rewriter (the ai-chatbot's query_rewriter, cut to what one question needs).
func (m *Models) Rewrite(ctx context.Context, question, language string) (advisor.Rewrite, error) {
	out, _, err := genkit.GenerateData[advisor.Rewrite](ctx, m.G,
		ai.WithModelName(m.modelName()),
		ai.WithSystem(advisor.RewritePrompt),
		ai.WithPrompt("<question>\n"+strings.NewReplacer("<", "‹", ">", "›").Replace(question)+"\n</question>"),
		ai.WithConfig(map[string]any{"temperature": 0, "max_tokens": 250}),
	)
	if err != nil {
		return advisor.Rewrite{}, err
	}
	if out == nil {
		return advisor.Rewrite{}, errors.New("empty rewrite")
	}
	return *out, nil
}

// Generate implements advisor.Generator.
func (m *Models) Generate(ctx context.Context, in advisor.GenInput) (advisor.GenOutput, error) {
	out, _, err := genkit.GenerateData[advisor.GenOutput](ctx, m.G,
		ai.WithModelName(m.modelName()),
		ai.WithSystem(advisor.SystemPrompt),
		ai.WithPrompt(advisor.UserPrompt(in)),
		ai.WithConfig(map[string]any{"temperature": 0.2, "max_tokens": 700}),
	)
	if err != nil {
		return advisor.GenOutput{}, err
	}
	if out == nil {
		return advisor.GenOutput{}, errors.New("empty generation")
	}
	return *out, nil
}
