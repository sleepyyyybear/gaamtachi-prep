// Package advisor is the question-answering pipeline: rewrite → embed → hybrid search → rerank →
// generate → guard. It depends only on small interfaces; Genkit, Qdrant and the HTTP rerank
// service are plugged in from outside (see internal/llm, internal/search, cmd/advisor).
//
// The shape follows the ai-chatbot's run_rag_pipeline (query_rewriter → retrievers → fuse →
// reranker → generator → citation grounding) with what a single anonymous question needs and
// nothing more: no stored conversation memory, no graph, no web lookup, nothing persisted.
package advisor

import (
	"context"
	_ "embed"
	"errors"
	"fmt"
	"log/slog"
	"math/rand"
	"sync"
	"time"
	"unicode/utf8"

	"github.com/gaamtachi/advisor/internal/observability"
	"github.com/gaamtachi/advisor/internal/sparse"
)

//go:embed prompts/system.md
var SystemPrompt string

//go:embed prompts/rewrite.md
var RewritePrompt string

var (
	// ErrNoEvidence: nothing in the guidelines answers the question. The phone shows "rejected".
	ErrNoEvidence = errors.New("no evidence")
	// ErrUnavailable: a failure on our side. The person's monthly count is given back.
	ErrUnavailable = errors.New("advisor unavailable")
	// ErrProviderUnavailable: the configured AI provider remained unavailable after retries.
	ErrProviderUnavailable = fmt.Errorf("%w: AI provider unavailable", ErrUnavailable)
)

const (
	multiQuerySearchLimit  = 20
	maxConcurrentQueries   = 3
	querySearchTimeout     = 5 * time.Second
	maxRerankCandidates    = 30
	maxFinalPassages       = 6
	maxPassagesPerDocument = 3
	reservedGuidelines     = 2
	maxProviderRetries     = 2
)

const (
	providerRetryBaseDelay = 500 * time.Millisecond
	providerRetryMaxDelay  = 2 * time.Second
)

// Passage is a piece of guideline text with where it came from.
type Passage struct {
	ID         string
	DocumentID string
	Title      string
	Version    string
	Language   string
	DocType    string
	Text       string
	Score      float64
}

type Rewrite struct {
	Standalone string   `json:"standalone"`
	Queries    []string `json:"queries"`
	Keywords   string   `json:"keywords"`
	Kind       string   `json:"kind"`
}

type retrievalQuery struct {
	text       string
	sparseText string
	language   string
	weight     float64
	limit      int
	timeout    time.Duration
}

type querySearchResult struct {
	passages []Passage
	err      error
}

type Ranked struct {
	Index int
	Score float64
}

type GenInput struct {
	Question       string
	Conversation   []ConversationTurn
	Language       string
	Streak         int
	Regimen        string
	Kind           string
	Classification Category
	Passages       []Passage
	Strict         bool // second attempt: remind the model of the output contract
}

type Step struct {
	Question string `json:"question"`
	Solution string `json:"solution"`
}

type Advice struct {
	Analysis []Step `json:"analysis"`
	Answer   string `json:"answer"`
	Used     []int  `json:"used"`
}

type Embedder interface {
	EmbedQuery(ctx context.Context, text string) ([]float32, error)
}

type Searcher interface {
	// Search runs dense + sparse retrieval fused with RRF. language "" means every language.
	// docTypes filters by doc_type.
	Search(ctx context.Context, dense []float32, sp sparse.Vector, language string, docTypes []string, k int) ([]Passage, error)
}

type Reranker interface {
	Rerank(ctx context.Context, query string, texts []string, topN int) ([]Ranked, error)
}

type Rewriter interface {
	Rewrite(ctx context.Context, question, language string) (Rewrite, error)
}

type Generator interface {
	Generate(ctx context.Context, in GenInput) (Advice, error)
}

type AskInput struct {
	Question       string
	Conversation   []ConversationTurn
	Streak         int
	Regimen        string // "" when unknown
	Language       string // "en" or "vi"
	Classification Category
}

type ConversationTurn struct {
	Question string `json:"question"`
	Answer   string `json:"answer"`
}

type Citation struct {
	Title   string `json:"title"`
	Version string `json:"version,omitempty"`
}

type AskOutput struct {
	Route     string     `json:"route"`
	Topic     string     `json:"topic,omitempty"`
	Answer    string     `json:"answer"`
	Citations []Citation `json:"citations"`
}

// Pipeline wires the stages. Reranker and Rewriter may be nil.
type Pipeline struct {
	Embed          Embedder
	Search         Searcher
	Rerank         Reranker
	Rewrite        Rewriter
	Generate       Generator
	Log            *slog.Logger
	RetrieveK      int
	TopN           int
	RerankMinScore *float64
	GroundingMin   float64 // 0: measured and logged, never enforced
	MinCandidates  int     // fewer than this in one language → search all languages
	retryWait      func(context.Context, time.Duration) error
}

type retryableGenerationError interface {
	RetryableGeneration() bool
}

func isRetryableGenerationError(err error) bool {
	var retryable retryableGenerationError
	return errors.As(err, &retryable) && retryable.RetryableGeneration()
}

func providerRetryCeiling(retry int) time.Duration {
	delay := providerRetryBaseDelay
	for i := 0; i < retry && delay < providerRetryMaxDelay; i++ {
		delay *= 2
		if delay > providerRetryMaxDelay {
			delay = providerRetryMaxDelay
		}
	}
	return delay
}

func providerRetryDelay(retry int) time.Duration {
	ceiling := int64(providerRetryCeiling(retry))
	floor := ceiling / 2
	return time.Duration(floor + rand.Int63n(ceiling-floor+1))
}

func (p *Pipeline) waitForProviderRetry(ctx context.Context, delay time.Duration) error {
	if p.retryWait != nil {
		return p.retryWait(ctx, delay)
	}
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-timer.C:
		return nil
	}
}

// Ask answers one question. It never logs or keeps the question, passages or answer.
func (p *Pipeline) Ask(ctx context.Context, in AskInput) (AskOutput, error) {
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}
	log := p.Log
	if log == nil {
		log = slog.Default()
	}
	if id := observability.RequestID(ctx); id != "" {
		log = log.With("request_id", id)
	}
	started := time.Now()
	stage := func(name string, since time.Time, status string, attrs ...any) {
		args := []any{"stage", name, "status", status, "duration_ms", time.Since(since).Milliseconds()}
		args = append(args, attrs...)
		log.Info("advisor stage", args...)
	}
	minCand := p.MinCandidates
	if minCand == 0 {
		minCand = 3
	}
	if in.Classification == CategorySuicidalIntent {
		return p.generateClassifiedCrisis(ctx, in, log, stage, started)
	}

	if IsUrgentQuestion(in.Question) {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Info("ask", "outcome", "urgent", "language", in.Language)
		return UrgentResponse(in.Language), nil
	}
	// 1. Rewrite. A failure falls back to the contextual question; it never blocks an answer.
	t := time.Now()
	contextualQuestion := contextualQuestion(in.Conversation, in.Question)
	rw := Rewrite{Standalone: contextualQuestion, Keywords: contextualQuestion, Kind: "OTHER"}
	rewriteStatus := "success"
	if p.Rewrite != nil {
		if r, err := p.Rewrite.Rewrite(ctx, contextualQuestion, in.Language); err == nil {
			rw = ValidateRewrite(r, contextualQuestion, in.Language)
		} else if err != nil {
			rewriteStatus = "error"
			attrs := []any{"action", "rewrite", "fallback", "original_question"}
			attrs = append(attrs, observability.ErrorAttrs(err)...)
			log.Error("rewrite failed, using the raw question", attrs...)
		}
	}
	stage("rewrite", t, rewriteStatus)
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}
	if rw.Kind == "EMERGENCY" {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Info("ask", "outcome", "urgent", "language", in.Language)
		return UrgentResponse(in.Language), nil
	}

	// 2. Embed and search.
	t = time.Now()
	queries := []retrievalQuery{{
		text: contextualQuestion, sparseText: rw.Keywords + " " + contextualQuestion,
		language: in.Language, weight: 2, limit: multiQuerySearchLimit, timeout: querySearchTimeout,
	}}
	for _, query := range rw.Queries {
		queries = append(queries, retrievalQuery{
			text: query, sparseText: query, weight: 1, limit: multiQuerySearchLimit, timeout: querySearchTimeout,
		})
	}
	queryResults, successfulQueries, failedQueries := p.searchQueries(ctx, queries, minCand)
	for i, result := range queryResults {
		if result.err != nil {
			attrs := []any{"action", "retrieve_query", "query_index", i, "language", queries[i].language}
			attrs = append(attrs, observability.ErrorAttrs(result.err)...)
			log.Error("advisor query failed", attrs...)
		}
	}
	if err := ctx.Err(); err != nil {
		stage("retrieve", t, "error", observability.ErrorAttrs(err)...)
		return AskOutput{}, err
	}
	if failedQueries > 0 {
		log.Error("query search partial failure", "action", "retrieve", "successful_queries", successfulQueries, "failed_queries", failedQueries)
	}
	if successfulQueries == 0 {
		if err := ctx.Err(); err != nil {
			stage("retrieve", t, "error", observability.ErrorAttrs(err)...)
			return AskOutput{}, err
		}
		log.Error("all query searches failed", "failed_queries", failedQueries)
		stage("retrieve", t, "error", "successful_queries", successfulQueries, "failed_queries", failedQueries)
		return AskOutput{}, ErrUnavailable
	}
	lists := make([][]Passage, 0, successfulQueries)
	weights := make([]float64, 0, successfulQueries)
	for i, result := range queryResults {
		if result.err != nil {
			continue
		}
		lists = append(lists, result.passages)
		weights = append(weights, queries[i].weight)
	}
	cands := fuseRankedPassages(lists, weights, reciprocalRankConstant)
	if err := ctx.Err(); err != nil {
		stage("retrieve", t, "error", observability.ErrorAttrs(err)...)
		return AskOutput{}, err
	}
	retrieveStatus := "success"
	if failedQueries > 0 || len(cands) == 0 {
		retrieveStatus = "error"
	}
	stage("retrieve", t, retrieveStatus, "successful_queries", successfulQueries,
		"failed_queries", failedQueries, "candidates", len(cands))
	if len(cands) == 0 {
		log.Info("ask", "outcome", "no_evidence", "candidates", 0, "ms", time.Since(started).Milliseconds())
		return AskOutput{}, ErrNoEvidence
	}

	// 3. Rerank. A failure keeps the fused order.
	t = time.Now()
	top := cands
	finalCount := finalPassageCount(p.TopN)
	rerankStatus := "success"
	rerankErrKind := ""
	if p.Rerank != nil {
		rerankCandidates := limitCandidatesPerDocument(cands, maxRerankCandidates, maxPassagesPerDocument)
		texts := make([]string, len(rerankCandidates))
		for i, c := range rerankCandidates {
			texts[i] = c.Text
		}
		if err := ctx.Err(); err != nil {
			stage("rerank", t, "error", observability.ErrorAttrs(err)...)
			return AskOutput{}, err
		}
		ranked, rerr := p.Rerank.Rerank(ctx, rw.Standalone, texts, len(rerankCandidates))
		if err := ctx.Err(); err != nil {
			stage("rerank", t, "error", observability.ErrorAttrs(err)...)
			return AskOutput{}, err
		}
		if rerr != nil || len(ranked) == 0 {
			rerankStatus = "error"
			rerankErrKind = "empty_result"
			if rerr != nil {
				rerankErrKind = kindOf(rerr)
			}
			attrs := []any{"action", "rerank", "fallback", "fused_order"}
			if rerr != nil {
				attrs = append(attrs, observability.ErrorAttrs(rerr)...)
			} else {
				attrs = append(attrs, "err_kind", "empty_result")
			}
			log.Error("rerank failed, keeping fused order", attrs...)
		} else {
			reranked := make([]Passage, 0, len(ranked))
			seen := make(map[int]bool, len(ranked))
			validRanking := true
			for _, r := range ranked {
				if r.Index < 0 || r.Index >= len(rerankCandidates) || seen[r.Index] {
					validRanking = false
					break
				}
				seen[r.Index] = true
				c := rerankCandidates[r.Index]
				c.Score = r.Score
				reranked = append(reranked, c)
			}
			if !validRanking || len(reranked) == 0 {
				rerankStatus = "error"
				rerankErrKind = "invalid_result"
				log.Error("rerank failed, keeping fused order",
					"action", "rerank", "fallback", "fused_order", "err_kind", "invalid_result",
					"candidate_count", len(rerankCandidates), "returned_count", len(ranked))
			} else {
				top = reranked
			}
			if validRanking && len(reranked) > 0 && p.RerankMinScore != nil && top[0].Score < *p.RerankMinScore {
				log.Info("ask", "outcome", "below_floor", "candidates", len(cands))
				stage("rerank", t, "error", "err_kind", "below_floor", "candidates", len(cands))
				return AskOutput{}, ErrNoEvidence
			}
		}
	}
	top = selectFinalPassages(top, finalCount, maxPassagesPerDocument, reservedGuidelines)
	if err := ctx.Err(); err != nil {
		stage("rerank", t, "error", observability.ErrorAttrs(err)...)
		return AskOutput{}, err
	}
	if len(top) == 0 {
		stage("rerank", t, "error", "err_kind", "no_evidence")
		return AskOutput{}, ErrNoEvidence
	}
	if rerankErrKind != "" {
		stage("rerank", t, rerankStatus, "err_kind", rerankErrKind, "candidates", len(top))
	} else {
		stage("rerank", t, rerankStatus, "candidates", len(top))
	}

	// 4. Generate, guard, and try once more with a stricter reminder.
	gin := GenInput{
		Question: in.Question, Conversation: in.Conversation, Language: in.Language, Streak: in.Streak, Regimen: in.Regimen,
		Kind: rw.Kind, Classification: in.Classification, Passages: top,
	}
	var out AskOutput
	generationStarted := time.Now()
	attempts := 0
	providerCalls := 0
	providerRetries := 0
	providerRetry := 0
	for attempt := 0; attempt < 2; attempt++ {
		if err := ctx.Err(); err != nil {
			attrs := append([]any{"attempts", attempts}, observability.ErrorAttrs(err)...)
			stage("generate", generationStarted, "error", attrs...)
			return AskOutput{}, err
		}
		gin.Strict = attempt == 1
		attempts = attempt + 1
		var g Advice
		var gerr error
		for {
			if err := ctx.Err(); err != nil {
				attrs := append([]any{"attempts", attempts, "provider_calls", providerCalls}, observability.ErrorAttrs(err)...)
				stage("generate", generationStarted, "error", attrs...)
				return AskOutput{}, err
			}
			providerCalls++
			g, gerr = p.Generate.Generate(ctx, gin)
			if err := ctx.Err(); err != nil {
				attrs := append([]any{"attempts", attempts, "provider_calls", providerCalls}, observability.ErrorAttrs(err)...)
				stage("generate", generationStarted, "error", attrs...)
				return AskOutput{}, err
			}
			if gerr == nil {
				break
			}
			message := "answer generation generator call failed"
			attrs := []any{"action", "generate", "stage", "generate", "step", "generator_call", "attempt", attempt + 1,
				"provider_call", providerCalls}
			var diagnostics interface {
				GenerationBoundary() string
				GenerationLogAttrs() []any
			}
			if errors.As(gerr, &diagnostics) {
				if diagnostics.GenerationBoundary() == "structured_output_decode" {
					message = "answer generation structured output decode failed"
				}
				attrs = append(attrs, diagnostics.GenerationLogAttrs()...)
			}
			attrs = append(attrs, observability.ErrorAttrs(gerr)...)
			log.Error(message, attrs...)
			if !isRetryableGenerationError(gerr) {
				break
			}
			if providerRetry >= maxProviderRetries {
				stage("generate", generationStarted, "error", "attempts", attempts,
					"provider_calls", providerCalls, "provider_retries", providerRetry, "reason", "provider_unavailable")
				log.Info("ask", "outcome", "provider_unavailable", "ms", time.Since(started).Milliseconds())
				return AskOutput{}, ErrProviderUnavailable
			}
			delay := providerRetryDelay(providerRetry)
			log.Info("retrying generation after transient provider failure", "action", "generate",
				"stage", "generate", "retry", providerRetry+1, "provider_call", providerCalls+1,
				"delay_ms", delay.Milliseconds())
			if err := p.waitForProviderRetry(ctx, delay); err != nil {
				attrs := append([]any{"attempts", attempts, "provider_calls", providerCalls}, observability.ErrorAttrs(err)...)
				stage("generate", generationStarted, "error", attrs...)
				return AskOutput{}, err
			}
			providerRetry++
			providerRetries++
		}
		if gerr != nil {
			continue
		}
		clean, gerr := Guard(g.Answer, g.Used, len(top))
		if gerr != nil {
			attrs := []any{"action", "guard_generated_answer", "stage", "generate", "step", "answer_guard", "attempt", attempt + 1}
			attrs = append(attrs, observability.ErrorAttrs(gerr)...)
			log.Error("guard rejected", attrs...)
			continue
		}
		used := usedPassages(top, g.Used)
		score := Grounding(clean, passageTexts(used), sparse.Fold, sparse.Tokens)
		log.Debug("grounding", "score", score)
		if p.GroundingMin > 0 && score < p.GroundingMin {
			log.Error("grounding below minimum", "action", "grounding_check", "stage", "generate", "step", "grounding_check", "outcome", "below_minimum",
				"attempt", attempt+1, "score", score, "minimum_score", p.GroundingMin)
			continue
		}
		cites := citations(used)
		if len(cites) == 0 {
			log.Error("no citable document", "action", "citation_check", "stage", "generate", "step", "citation_check", "outcome", "no_citable_document",
				"attempt", attempt+1, "used_count", len(g.Used), "candidate_count", len(top))
			continue
		}
		out = AskOutput{Answer: clean, Citations: cites}
		if err := ctx.Err(); err != nil {
			attrs := append([]any{"attempts", attempts}, observability.ErrorAttrs(err)...)
			stage("generate", generationStarted, "error", attrs...)
			return AskOutput{}, err
		}
		stage("generate", generationStarted, "success", "attempts", attempts,
			"provider_calls", providerCalls, "provider_retries", providerRetries)
		log.Info("ask", "outcome", "ok", "language", in.Language, "kind", rw.Kind,
			"candidates", len(cands), "used", len(used), "grounding", score,
			"attempts", attempt+1, "provider_calls", providerCalls, "provider_retries", providerRetries,
			"ms", time.Since(started).Milliseconds())
		return out, nil
	}
	if err := ctx.Err(); err != nil {
		attrs := append([]any{"attempts", attempts}, observability.ErrorAttrs(err)...)
		stage("generate", generationStarted, "error", attrs...)
		return AskOutput{}, err
	}
	stage("generate", generationStarted, "error", "attempts", attempts, "provider_calls", providerCalls,
		"provider_retries", providerRetries, "reason", "unavailable")
	log.Info("ask", "outcome", "unavailable", "ms", time.Since(started).Milliseconds())
	return AskOutput{}, ErrUnavailable
}

func (p *Pipeline) generateClassifiedCrisis(ctx context.Context, in AskInput, log *slog.Logger, stage func(string, time.Time, string, ...any), started time.Time) (AskOutput, error) {
	if p.Generate == nil {
		stage("generate", time.Now(), "error", "reason", "generator_unavailable")
		return UrgentResponse(in.Language), nil
	}
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}

	generationStarted := time.Now()
	input := GenInput{
		Question: in.Question, Conversation: in.Conversation, Language: in.Language,
		Streak: in.Streak, Regimen: in.Regimen, Classification: in.Classification,
	}
	for attempt := 0; attempt < 2; attempt++ {
		if err := ctx.Err(); err != nil {
			attrs := append([]any{"attempts", attempt}, observability.ErrorAttrs(err)...)
			stage("generate", generationStarted, "error", attrs...)
			return AskOutput{}, err
		}
		input.Strict = attempt == 1
		advice, err := p.Generate.Generate(ctx, input)
		if ctx.Err() != nil {
			attrs := append([]any{"attempts", attempt + 1}, observability.ErrorAttrs(ctx.Err())...)
			stage("generate", generationStarted, "error", attrs...)
			return AskOutput{}, ctx.Err()
		}
		if err == nil {
			answer, guardErr := Guard(advice.Answer, advice.Used, 0)
			if guardErr == nil {
				stage("generate", generationStarted, "success", "attempts", attempt+1)
				log.Info("ask", "outcome", "classified_crisis", "language", in.Language,
					"attempts", attempt+1, "ms", time.Since(started).Milliseconds())
				return AskOutput{Answer: answer, Citations: []Citation{}}, nil
			}
			err = guardErr
		}
		attrs := []any{"action", "generate_classified_crisis", "attempt", attempt + 1}
		attrs = append(attrs, observability.ErrorAttrs(err)...)
		log.Error("classified crisis generation failed", attrs...)
	}
	stage("generate", generationStarted, "error", "attempts", 2, "reason", "unavailable")
	return UrgentResponse(in.Language), nil
}

func (p *Pipeline) searchQueries(ctx context.Context, queries []retrievalQuery, minCandidates int) ([]querySearchResult, int, int) {
	results := make([]querySearchResult, len(queries))
	semaphore := make(chan struct{}, maxConcurrentQueries)
	var workers sync.WaitGroup
	for index, query := range queries {
		workers.Add(1)
		go func(index int, query retrievalQuery) {
			defer workers.Done()
			select {
			case semaphore <- struct{}{}:
			case <-ctx.Done():
				results[index].err = ctx.Err()
				return
			}
			defer func() { <-semaphore }()
			queryCtx := ctx
			cancel := func() {}
			if query.timeout > 0 {
				queryCtx, cancel = context.WithTimeout(ctx, query.timeout)
			}
			defer cancel()
			passages, err := p.searchQuery(queryCtx, query, minCandidates)
			results[index] = querySearchResult{passages: passages, err: err}
		}(index, query)
	}
	workers.Wait()
	successful, failed := 0, 0
	for _, result := range results {
		if result.err != nil {
			failed++
		} else {
			successful++
		}
	}
	return results, successful, failed
}

func (p *Pipeline) searchQuery(ctx context.Context, query retrievalQuery, minCandidates int) ([]Passage, error) {
	dense, err := p.Embed.EmbedQuery(ctx, query.text)
	if err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	sp := sparse.Query(query.sparseText)
	groups := [][]string{{"guideline"}, {"book", "education", "research"}}
	type groupResult struct {
		index    int
		passages []Passage
		err      error
	}
	outcomes := make(chan groupResult, len(groups))
	launched := 0
	for index, docTypes := range groups {
		if err := ctx.Err(); err != nil {
			break
		}
		launched++
		go func(index int, docTypes []string) {
			passages, err := p.searchWithLanguageFallback(ctx, dense, sp, query.language, docTypes, query.limit, minCandidates)
			outcomes <- groupResult{index: index, passages: passages, err: err}
		}(index, docTypes)
	}
	if launched == 0 {
		return nil, ctx.Err()
	}
	results := make([]groupResult, len(groups))
	for range launched {
		result := <-outcomes
		results[result.index] = result
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	var passages []Passage
	var searchErrors []error
	successfulGroups := 0
	for _, result := range results {
		if result.err != nil {
			searchErrors = append(searchErrors, result.err)
			continue
		}
		successfulGroups++
		passages = mergePassages(passages, result.passages)
	}
	if successfulGroups == 0 {
		return nil, errors.Join(searchErrors...)
	}
	return passages, nil
}

func (p *Pipeline) searchWithLanguageFallback(ctx context.Context, dense []float32, sp sparse.Vector, language string, docTypes []string, limit, minCandidates int) ([]Passage, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	localized, err := p.Search.Search(ctx, dense, sp, language, docTypes, limit)
	if ctxErr := ctx.Err(); ctxErr != nil {
		return nil, ctxErr
	}
	if language == "" {
		return localized, err
	}
	if err != nil {
		if ctxErr := ctx.Err(); ctxErr != nil {
			return nil, ctxErr
		}
		allLanguages, fallbackErr := p.Search.Search(ctx, dense, sp, "", docTypes, limit)
		if ctxErr := ctx.Err(); ctxErr != nil {
			return nil, ctxErr
		}
		if fallbackErr != nil {
			return nil, errors.Join(err, fallbackErr)
		}
		return allLanguages, nil
	}
	if len(localized) >= minCandidates {
		return localized, nil
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	allLanguages, fallbackErr := p.Search.Search(ctx, dense, sp, "", docTypes, limit)
	if ctxErr := ctx.Err(); ctxErr != nil {
		return nil, ctxErr
	}
	if fallbackErr != nil {
		return localized, nil
	}
	return mergePassages(localized, allLanguages), nil
}

func usedPassages(top []Passage, used []int) []Passage {
	seen := map[int]bool{}
	var out []Passage
	for _, n := range used {
		if n >= 1 && n <= len(top) && !seen[n] {
			seen[n] = true
			out = append(out, top[n-1])
		}
	}
	return out
}

func mergePassages(a, b []Passage) []Passage {
	seen := make(map[string]bool, len(a)+len(b))
	out := make([]Passage, 0, len(a)+len(b))
	for _, p := range a {
		if !seen[p.ID] {
			seen[p.ID] = true
			out = append(out, p)
		}
	}
	for _, p := range b {
		if !seen[p.ID] {
			seen[p.ID] = true
			out = append(out, p)
		}
	}
	return out
}

func passageTexts(ps []Passage) []string {
	out := make([]string, len(ps))
	for i, p := range ps {
		out[i] = p.Text
	}
	return out
}

// citations come from the documents of the passages the model said it used, never from text the
// model typed. Two passages from the same document and version make one citation.
func citations(used []Passage) []Citation {
	seen := map[Citation]bool{}
	var out []Citation
	for _, p := range used {
		c := Citation{Title: p.Title, Version: p.Version}
		if c.Title != "" && !seen[c] {
			seen[c] = true
			out = append(out, c)
		}
	}
	return out
}

// kindOf describes an error without its text (provider errors can echo request bodies).
func kindOf(err error) string {
	switch {
	case err == nil:
		return "none"
	case errors.Is(err, context.DeadlineExceeded):
		return "timeout"
	case errors.Is(err, context.Canceled):
		return "canceled"
	default:
		return "error"
	}
}

// RuneLen is exported for handlers that validate question length.
func RuneLen(s string) int { return utf8.RuneCountInString(s) }
