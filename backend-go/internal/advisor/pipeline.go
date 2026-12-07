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
	"strings"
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

// Passage is a piece of guideline text with where it came from.
type Passage struct {
	ID       string
	Title    string
	Version  string
	Language string
	DocType  string
	Text     string
	Score    float64
}

type Rewrite struct {
	Standalone string `json:"standalone"`
	Keywords   string `json:"keywords"`
	Kind       string `json:"kind"`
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

type GenOutput struct {
	Answer string `json:"answer"`
	Used   []int  `json:"used"`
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
	Generate(ctx context.Context, in GenInput) (GenOutput, error)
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

	Report(ctx, StageUnderstanding)
	// 1. Rewrite. A failure falls back to the raw question; it never blocks an answer.
	t := time.Now()
	rw := Rewrite{Standalone: in.Question, Keywords: in.Question, Kind: "OTHER"}
	if p.Rewrite != nil {
		if r, err := p.Rewrite.Rewrite(ctx, in.Question, in.Language); err == nil && strings.TrimSpace(r.Standalone) != "" {
			rw = r
			if strings.TrimSpace(rw.Keywords) == "" {
				rw.Keywords = in.Question
			}
		} else if err != nil {
			log.Warn("rewrite failed, using the raw question", "err_kind", kindOf(err))
		}
	}
	stage("rewrite", t)

	// 2. Embed and search.
	Report(ctx, StageSearching)
	t = time.Now()
	dense, err := p.Embed.EmbedQuery(ctx, rw.Standalone)
	if err != nil {
		log.Error("embed failed", "err_kind", kindOf(err))
		return AskOutput{}, ErrUnavailable
	}
	sp := sparse.Query(rw.Keywords + " " + rw.Standalone)

	guidelineTypes := []string{"guideline"}
	backgroundTypes := []string{"book", "education", "research"}

	guidelines, gerr := p.Search.Search(ctx, dense, sp, in.Language, guidelineTypes, p.RetrieveK)
	if gerr == nil && len(guidelines) < minCand {
		allLangG, fbErr := p.Search.Search(ctx, dense, sp, "", guidelineTypes, p.RetrieveK)
		if fbErr == nil {
			guidelines = mergePassages(guidelines, allLangG)
		} else {
			gerr = fbErr
		}
	}
	if gerr != nil {
		log.Error("guideline search failed", "err_kind", kindOf(gerr))
		return AskOutput{}, ErrUnavailable
	}

	var background []Passage
	bg, bgErr := p.Search.Search(ctx, dense, sp, in.Language, backgroundTypes, p.RetrieveK)
	if bgErr == nil {
		if len(bg) < minCand {
			allLangBg, fbErr := p.Search.Search(ctx, dense, sp, "", backgroundTypes, p.RetrieveK)
			if fbErr == nil {
				bg = mergePassages(bg, allLangBg)
			}
		}
		background = bg
	} else {
		log.Warn("background search failed, continuing with guidelines", "err_kind", kindOf(bgErr))
	}

	cands := mergePassages(guidelines, background)
	stage("retrieve", t)
	if len(cands) == 0 {
		log.Info("ask", "outcome", "no_evidence", "candidates", 0, "ms", time.Since(started).Milliseconds())
		return AskOutput{}, ErrNoEvidence
	}

	// 3. Rerank. A failure keeps the fused order.
	Report(ctx, StageRanking)
	t = time.Now()
	top := cands
	if p.Rerank != nil {
		texts := make([]string, len(cands))
		for i, c := range cands {
			texts[i] = c.Text
		}
		ranked, rerr := p.Rerank.Rerank(ctx, rw.Standalone, texts, p.TopN)
		if rerr != nil || len(ranked) == 0 {
			log.Warn("rerank failed, keeping fused order", "err_kind", kindOf(rerr))
		} else {
			reranked := make([]Passage, 0, len(ranked))
			seen := make(map[int]bool, len(ranked))
			validRanking := true
			for _, r := range ranked {
				if r.Index < 0 || r.Index >= len(cands) || seen[r.Index] {
					validRanking = false
					break
				}
				seen[r.Index] = true
				c := cands[r.Index]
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
	if len(top) > p.TopN {
		top = top[:p.TopN]
	}
	stage("rerank", t)

	// 4. Generate, guard, and try once more with a stricter reminder.
	gin := GenInput{
		Question: in.Question, Language: in.Language, Streak: in.Streak, Regimen: in.Regimen,
		Kind: rw.Kind, Passages: top,
	}
	var out AskOutput
	for attempt := 0; attempt < 2; attempt++ {
		gin.Strict = attempt == 1
		if attempt == 0 {
			Report(ctx, StageWriting)
		} else {
			Report(ctx, StageChecking)
		}
		t = time.Now()
		g, gerr := p.Generate.Generate(ctx, gin)
		stage("generate", t)
		if gerr != nil {
			log.Warn("generate failed", "attempt", attempt+1, "err_kind", kindOf(gerr))
			if ctx.Err() != nil {
				break
			}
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
		log.Info("ask", "outcome", "ok", "language", in.Language, "kind", rw.Kind,
			"candidates", len(cands), "used", len(used), "grounding", score,
			"attempts", attempt+1, "ms", time.Since(started).Milliseconds())
		return out, nil
	}
	log.Info("ask", "outcome", "unavailable", "ms", time.Since(started).Milliseconds())
	return AskOutput{}, ErrUnavailable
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
