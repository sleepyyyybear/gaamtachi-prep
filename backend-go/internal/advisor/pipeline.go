// Package advisor is the question-answering pipeline: rewrite → embed → hybrid search → rerank →
// generate → guard. It depends only on small interfaces; Genkit, Qdrant and the HTTP rerank
// service are plugged in from outside (see internal/llm, internal/search, cmd/advisor).
//
// The shape follows the ai-chatbot's run_rag_pipeline (query_rewriter → retrievers → fuse →
// reranker → generator → citation grounding) with what a single anonymous question needs and
// nothing more: no conversation memory, no graph, no web lookup, nothing stored.
package advisor

import (
	"context"
	_ "embed"
	"errors"
	"log/slog"
	"sync"
	"time"
	"unicode/utf8"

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
)

const (
	multiQuerySearchLimit  = 20
	maxConcurrentQueries   = 3
	querySearchTimeout     = 5 * time.Second
	maxRerankCandidates    = 30
	maxFinalPassages       = 6
	maxPassagesPerDocument = 3
	reservedGuidelines     = 2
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
	Question string
	Language string
	Streak   int
	Regimen  string
	Kind     string
	Passages []Passage
	Strict   bool // second attempt: remind the model of the output contract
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
	Question string
	Streak   int
	Regimen  string // "" when unknown
	Language string // "en" or "vi"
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
	started := time.Now()
	stage := func(name string, since time.Time) {
		log.Debug("stage", "stage", name, "ms", time.Since(since).Milliseconds())
	}
	minCand := p.MinCandidates
	if minCand == 0 {
		minCand = 3
	}

	if IsUrgentQuestion(in.Question) {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Info("ask", "outcome", "urgent", "language", in.Language)
		return UrgentResponse(in.Language), nil
	}
	// 1. Rewrite. A failure falls back to the raw question; it never blocks an answer.
	t := time.Now()
	rw := Rewrite{Standalone: in.Question, Keywords: in.Question, Kind: "OTHER"}
	if p.Rewrite != nil {
		if r, err := p.Rewrite.Rewrite(ctx, in.Question, in.Language); err == nil {
			rw = ValidateRewrite(r, in.Question, in.Language)
		} else if err != nil {
			log.Warn("rewrite failed, using the raw question", "err_kind", kindOf(err))
		}
	}
	stage("rewrite", t)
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
		text: in.Question, sparseText: rw.Keywords + " " + in.Question,
		language: in.Language, weight: 2, limit: multiQuerySearchLimit, timeout: querySearchTimeout,
	}}
	for _, query := range rw.Queries {
		queries = append(queries, retrievalQuery{
			text: query, sparseText: query, weight: 1, limit: multiQuerySearchLimit, timeout: querySearchTimeout,
		})
	}
	queryResults, successfulQueries, failedQueries := p.searchQueries(ctx, queries, minCand)
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}
	if failedQueries > 0 {
		log.Warn("query search partial failure", "successful_queries", successfulQueries, "failed_queries", failedQueries)
	}
	if successfulQueries == 0 {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Error("all query searches failed", "failed_queries", failedQueries)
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
	stage("retrieve", t)
	if len(cands) == 0 {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Info("ask", "outcome", "no_evidence", "candidates", 0, "ms", time.Since(started).Milliseconds())
		return AskOutput{}, ErrNoEvidence
	}

	// 3. Rerank. A failure keeps the fused order.
	t = time.Now()
	top := cands
	finalCount := finalPassageCount(p.TopN)
	if p.Rerank != nil {
		rerankCandidates := limitCandidatesPerDocument(cands, maxRerankCandidates, maxPassagesPerDocument)
		texts := make([]string, len(rerankCandidates))
		for i, c := range rerankCandidates {
			texts[i] = c.Text
		}
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		ranked, rerr := p.Rerank.Rerank(ctx, rw.Standalone, texts, len(rerankCandidates))
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		if rerr != nil || len(ranked) == 0 {
			log.Warn("rerank failed, keeping fused order", "err_kind", kindOf(rerr))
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
				log.Warn("rerank failed, keeping fused order", "err_kind", "invalid_result")
			} else {
				top = reranked
			}
			if validRanking && len(reranked) > 0 && p.RerankMinScore != nil && top[0].Score < *p.RerankMinScore {
				log.Info("ask", "outcome", "below_floor", "candidates", len(cands))
				return AskOutput{}, ErrNoEvidence
			}
		}
	}
	top = selectFinalPassages(top, finalCount, maxPassagesPerDocument, reservedGuidelines)
	stage("rerank", t)
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}
	if len(top) == 0 {
		return AskOutput{}, ErrNoEvidence
	}

	// 4. Generate, guard, and try once more with a stricter reminder.
	gin := GenInput{
		Question: in.Question, Language: in.Language, Streak: in.Streak, Regimen: in.Regimen,
		Kind: rw.Kind, Passages: top,
	}
	var out AskOutput
	for attempt := 0; attempt < 2; attempt++ {
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		gin.Strict = attempt == 1
		t = time.Now()
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		g, gerr := p.Generate.Generate(ctx, gin)
		stage("generate", t)
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		if gerr != nil {
			log.Warn("generate failed", "attempt", attempt+1, "err_kind", kindOf(gerr))
			continue
		}
		clean, gerr := Guard(g.Answer, g.Used, len(top))
		if gerr != nil {
			log.Warn("guard rejected", "attempt", attempt+1)
			continue
		}
		used := usedPassages(top, g.Used)
		score := Grounding(clean, passageTexts(used), sparse.Fold, sparse.Tokens)
		log.Debug("grounding", "score", score)
		if p.GroundingMin > 0 && score < p.GroundingMin {
			log.Warn("grounding below minimum", "attempt", attempt+1, "score", score)
			continue
		}
		cites := citations(used)
		if len(cites) == 0 {
			log.Warn("no citable document", "attempt", attempt+1)
			continue
		}
		out = AskOutput{Answer: clean, Citations: cites}
		if err := ctx.Err(); err != nil {
			return AskOutput{}, err
		}
		log.Info("ask", "outcome", "ok", "language", in.Language, "kind", rw.Kind,
			"candidates", len(cands), "used", len(used), "grounding", score,
			"attempts", attempt+1, "ms", time.Since(started).Milliseconds())
		return out, nil
	}
	if err := ctx.Err(); err != nil {
		return AskOutput{}, err
	}
	log.Info("ask", "outcome", "unavailable", "ms", time.Since(started).Milliseconds())
	return AskOutput{}, ErrUnavailable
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
