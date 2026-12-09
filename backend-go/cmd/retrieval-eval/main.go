package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log/slog"
	"math"
	"os"
	"os/signal"
	"sort"
	"strings"
	"syscall"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/search"
)

const passageLimit = 6

type benchmarkCase struct {
	ID                 string   `json:"id"`
	Question           string   `json:"question"`
	Language           string   `json:"language"`
	Category           string   `json:"category"`
	Split              string   `json:"split"`
	RelevantPassageIDs []string `json:"relevant_passage_ids"`
}

type caseResult struct {
	language       string
	category       string
	relevant       int
	retrieved      int
	reciprocalRank float64
	latency        time.Duration
}

type metricSummary struct {
	Cases            int     `json:"cases"`
	RelevantCases    int     `json:"relevant_cases"`
	UnlabeledCases   int     `json:"unlabeled_cases"`
	RecallAt6        float64 `json:"recall_at_6"`
	MRRAt6           float64 `json:"mrr_at_6"`
	P95LatencyMillis int64   `json:"p95_latency_ms"`
}

type dimensionSummary struct {
	Name string `json:"name"`
	metricSummary
}

type evaluationReport struct {
	RetrievalMode   string             `json:"retrieval_mode"`
	Split           string             `json:"split"`
	RerankerMode    string             `json:"reranker_mode"`
	RerankerEnabled bool               `json:"reranker_enabled"`
	Total           metricSummary      `json:"total"`
	ByLanguage      []dimensionSummary `json:"by_language"`
	ByCategory      []dimensionSummary `json:"by_category"`
}

type retrievalCollector struct {
	passages []advisor.Passage
}

func (g *retrievalCollector) Generate(_ context.Context, in advisor.GenInput) (advisor.Advice, error) {
	g.passages = append(g.passages[:0], in.Passages...)
	return advisor.Advice{Answer: "Evaluation completed.", Used: []int{1}}, nil
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func run() error {
	datasetPath := flag.String("dataset", "internal/advisor/testdata/retrieval_eval.json", "path to the synthetic retrieval dataset")
	split := flag.String("split", "holdout", "dataset split: train, holdout, or all")
	reranker := flag.String("reranker", "off", "reranker setting: off or on (Decision 1)")
	flag.Parse()
	if *split != "train" && *split != "holdout" && *split != "all" {
		return fmt.Errorf("split must be train, holdout, or all")
	}
	rerankerMode, err := configureReranker(*reranker)
	if err != nil {
		return err
	}

	cases, err := loadCases(*datasetPath)
	if err != nil {
		return err
	}
	selected := selectSplit(cases, *split)
	if len(selected) == 0 {
		return fmt.Errorf("dataset split %q has no cases", *split)
	}

	cfg, err := config.Load()
	if err != nil {
		return fmt.Errorf("load backend configuration: %w", err)
	}
	if cfg.RetrieveK < passageLimit {
		return fmt.Errorf("RETRIEVE_K must be at least %d for Recall@6 evaluation", passageLimit)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	_, _, _, rewriteService, embedService, rerankService, err := llm.BuildModels(ctx, cfg)
	if err != nil {
		return fmt.Errorf("build model services: %w", err)
	}
	if rerankerMode != "off" && rerankService == nil {
		return fmt.Errorf("reranker=on requires Decision 1 configuration")
	}
	index, err := search.New(search.Config{
		Host: cfg.QdrantHost, Port: cfg.QdrantPort, APIKey: cfg.QdrantAPIKey, TLS: cfg.QdrantTLS,
		Collection: cfg.QdrantCollection,
	})
	if err != nil {
		return fmt.Errorf("create Qdrant client: %w", err)
	}
	defer func() { _ = index.Close() }()

	collector := &retrievalCollector{}
	pipeline := &advisor.Pipeline{
		Embed: embedService, Search: index, Rewrite: rewriteService, Rerank: rerankService, Generate: collector,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)), RetrieveK: cfg.RetrieveK,
		TopN: passageLimit, RerankMinScore: cfg.RerankMinScore,
	}

	results := make([]caseResult, 0, len(selected))
	for _, item := range selected {
		collector.passages = nil
		caseCtx, cancel := context.WithTimeout(ctx, cfg.AdvisorTimeout)
		started := time.Now()
		_, askErr := pipeline.Ask(caseCtx, advisor.AskInput{Question: item.Question, Language: item.Language})
		latency := time.Since(started)
		cancel()
		if askErr != nil && !errors.Is(askErr, advisor.ErrNoEvidence) {
			return fmt.Errorf("benchmark case %s failed: %w", item.ID, askErr)
		}
		result := caseResult{
			language: item.Language, category: item.Category, latency: latency,
		}
		for range item.RelevantPassageIDs {
			result.relevant++
		}
		for rank, passage := range collector.passages {
			for _, passageID := range item.RelevantPassageIDs {
				if passage.ID == passageID {
					result.retrieved++
					if result.reciprocalRank == 0 {
						result.reciprocalRank = 1 / float64(rank+1)
					}
					break
				}
			}
		}
		results = append(results, result)
	}

	report := makeReport(results, *split, rerankerMode)
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(report); err != nil {
		return fmt.Errorf("write evaluation report: %w", err)
	}
	return nil
}

func configureReranker(mode string) (string, error) {
	provider, model := "", ""
	switch mode {
	case "off":
	case "on":
		provider, model = "google_decisions", "gemini-decision-1"
	default:
		return "", fmt.Errorf("reranker must be off or on")
	}
	if err := os.Setenv("RERANK_PROVIDER", provider); err != nil {
		return "", fmt.Errorf("configure reranker provider: %w", err)
	}
	if err := os.Setenv("RERANK_MODEL", model); err != nil {
		return "", fmt.Errorf("configure reranker model: %w", err)
	}
	if mode == "on" {
		return "google_decisions", nil
	}
	return "off", nil
}

func loadCases(path string) ([]benchmarkCase, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read benchmark dataset: %w", err)
	}
	var cases []benchmarkCase
	if err := json.Unmarshal(data, &cases); err != nil {
		return nil, fmt.Errorf("decode benchmark dataset: %w", err)
	}
	if err := validateCases(cases); err != nil {
		return nil, fmt.Errorf("invalid benchmark dataset: %w", err)
	}
	return cases, nil
}

func validateCases(cases []benchmarkCase) error {
	if len(cases) < 80 || len(cases) > 100 {
		return fmt.Errorf("expected 80 to 100 cases, got %d", len(cases))
	}
	seen := make(map[string]bool, len(cases))
	holdout := 0
	for _, item := range cases {
		if item.ID == "" || seen[item.ID] {
			return fmt.Errorf("case IDs must be non-empty and unique")
		}
		seen[item.ID] = true
		if strings.TrimSpace(item.Question) == "" || item.Category == "" {
			return fmt.Errorf("case %s is missing question or category", item.ID)
		}
		if item.Language != "en" && item.Language != "vi" {
			return fmt.Errorf("case %s has invalid language", item.ID)
		}
		if item.Split != "train" && item.Split != "holdout" {
			return fmt.Errorf("case %s has invalid split", item.ID)
		}
		if item.Split == "holdout" {
			holdout++
		}
		if item.Category == "off_topic" && len(item.RelevantPassageIDs) != 0 {
			return fmt.Errorf("off-topic case %s must have no relevant passage IDs", item.ID)
		}
		if item.Category != "off_topic" && len(item.RelevantPassageIDs) == 0 {
			return fmt.Errorf("relevant case %s must have at least one labeled passage ID", item.ID)
		}
		passages := make(map[string]bool, len(item.RelevantPassageIDs))
		for _, id := range item.RelevantPassageIDs {
			if strings.TrimSpace(id) == "" || passages[id] {
				return fmt.Errorf("case %s has a blank or duplicate passage ID", item.ID)
			}
			passages[id] = true
		}
	}
	ratio := float64(holdout) / float64(len(cases))
	if ratio < 0.25 || ratio > 0.4 {
		return fmt.Errorf("holdout split must be about one third of the cases")
	}
	return nil
}

func selectSplit(cases []benchmarkCase, split string) []benchmarkCase {
	if split == "all" {
		return cases
	}
	selected := make([]benchmarkCase, 0, len(cases))
	for _, item := range cases {
		if item.Split == split {
			selected = append(selected, item)
		}
	}
	return selected
}

func makeReport(results []caseResult, split, rerankerMode string) evaluationReport {
	return evaluationReport{
		RetrievalMode: "rag_fusion", Split: split, RerankerMode: rerankerMode, RerankerEnabled: rerankerMode != "off",
		Total: summarize(results), ByLanguage: summarizeBy(results, func(result caseResult) string { return result.language }),
		ByCategory: summarizeBy(results, func(result caseResult) string { return result.category }),
	}
}

func summarizeBy(results []caseResult, key func(caseResult) string) []dimensionSummary {
	groups := make(map[string][]caseResult)
	for _, result := range results {
		name := key(result)
		groups[name] = append(groups[name], result)
	}
	names := make([]string, 0, len(groups))
	for name := range groups {
		names = append(names, name)
	}
	sort.Strings(names)
	sections := make([]dimensionSummary, 0, len(names))
	for _, name := range names {
		sections = append(sections, dimensionSummary{Name: name, metricSummary: summarize(groups[name])})
	}
	return sections
}

func summarize(results []caseResult) metricSummary {
	var totalRecall, totalReciprocalRank float64
	relevantCases, unlabeledCases := 0, 0
	latencies := make([]time.Duration, 0, len(results))
	for _, result := range results {
		latencies = append(latencies, result.latency)
		if result.relevant == 0 {
			unlabeledCases++
			continue
		}
		relevantCases++
		totalRecall += float64(result.retrieved) / float64(result.relevant)
		totalReciprocalRank += result.reciprocalRank
	}
	if relevantCases > 0 {
		totalRecall /= float64(relevantCases)
		totalReciprocalRank /= float64(relevantCases)
	}
	return metricSummary{
		Cases: len(results), RelevantCases: relevantCases, UnlabeledCases: unlabeledCases,
		RecallAt6: totalRecall, MRRAt6: totalReciprocalRank, P95LatencyMillis: p95Millis(latencies),
	}
}

func p95Millis(values []time.Duration) int64 {
	if len(values) == 0 {
		return 0
	}
	sorted := append([]time.Duration(nil), values...)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i] < sorted[j] })
	index := int(math.Ceil(0.95*float64(len(sorted)))) - 1
	return int64(math.Round(float64(sorted[index]) / float64(time.Millisecond)))
}
