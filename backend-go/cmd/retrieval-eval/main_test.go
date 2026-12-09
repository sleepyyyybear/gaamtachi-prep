package main

import (
	"math"
	"os"
	"testing"
	"time"
)

func TestBenchmarkDatasetHasBilingualHoldout(t *testing.T) {
	cases, err := loadCases("../../internal/advisor/testdata/retrieval_eval.json")
	if err != nil {
		t.Fatalf("load benchmark dataset: %v", err)
	}
	if len(cases) != 98 {
		t.Fatalf("dataset contains %d cases, want 98", len(cases))
	}
	if got := len(selectSplit(cases, "holdout")); got != 30 {
		t.Fatalf("holdout contains %d cases, want 30", got)
	}
	if got := len(selectSplit(cases, "train")); got != 68 {
		t.Fatalf("train contains %d cases, want 68", got)
	}
}

func TestSummarizeComputesRecallMRRAndP95(t *testing.T) {
	results := []caseResult{
		{language: "en", category: "pep", relevant: 2, retrieved: 1, reciprocalRank: 0.5, latency: 10 * time.Millisecond},
		{language: "vi", category: "missed_dose", relevant: 1, retrieved: 1, reciprocalRank: 1, latency: 20 * time.Millisecond},
		{language: "en", category: "off_topic", latency: 100 * time.Millisecond},
	}

	got := summarize(results)
	if got.Cases != 3 || got.RelevantCases != 2 || got.UnlabeledCases != 1 {
		t.Fatalf("summary counts = %+v", got)
	}
	if math.Abs(got.RecallAt6-0.75) > 1e-9 {
		t.Fatalf("Recall@6 = %v, want 0.75", got.RecallAt6)
	}
	if math.Abs(got.MRRAt6-0.75) > 1e-9 {
		t.Fatalf("MRR@6 = %v, want 0.75", got.MRRAt6)
	}
	if got.P95LatencyMillis != 100 {
		t.Fatalf("p95 latency = %dms, want 100ms", got.P95LatencyMillis)
	}
}

func TestConfigureRerankerMode(t *testing.T) {
	t.Run("off disables reranker", func(t *testing.T) {
		t.Setenv("RERANK_PROVIDER", "google_decisions")
		t.Setenv("RERANK_MODEL", "gemini-decision-1")
		mode, err := configureReranker("off")
		if err != nil {
			t.Fatalf("configureReranker(): %v", err)
		}
		if mode != "off" || getEnv("RERANK_PROVIDER") != "" || getEnv("RERANK_MODEL") != "" {
			t.Fatalf("off mode = %q, provider=%q model=%q", mode, getEnv("RERANK_PROVIDER"), getEnv("RERANK_MODEL"))
		}
	})
	t.Run("on selects Decision 1", func(t *testing.T) {
		t.Setenv("RERANK_PROVIDER", "openai")
		t.Setenv("RERANK_MODEL", "old-model")
		mode, err := configureReranker("on")
		if err != nil {
			t.Fatalf("configureReranker(): %v", err)
		}
		if mode != "google_decisions" || getEnv("RERANK_PROVIDER") != "google_decisions" || getEnv("RERANK_MODEL") != "gemini-decision-1" {
			t.Fatalf("on mode = %q, provider=%q model=%q", mode, getEnv("RERANK_PROVIDER"), getEnv("RERANK_MODEL"))
		}
	})
	if _, err := configureReranker("prompt"); err == nil {
		t.Fatal("configureReranker accepted unsupported mode")
	}
}

func TestEvaluationReportIdentifiesRerankerMode(t *testing.T) {
	for _, mode := range []string{"off", "google_decisions"} {
		report := makeReport(nil, "holdout", mode)
		if report.RetrievalMode != "rag_fusion" {
			t.Fatalf("retrieval mode = %q, want rag_fusion", report.RetrievalMode)
		}
		if report.RerankerMode != mode || report.RerankerEnabled != (mode != "off") {
			t.Fatalf("reranker mode/enabled = %q/%v, want %q/%v", report.RerankerMode, report.RerankerEnabled, mode, mode != "off")
		}
	}
}

func getEnv(name string) string { return os.Getenv(name) }

func TestValidateCasesRejectsDuplicateIDs(t *testing.T) {
	cases, err := loadCases("../../internal/advisor/testdata/retrieval_eval.json")
	if err != nil {
		t.Fatalf("load benchmark dataset: %v", err)
	}
	cases[1].ID = cases[0].ID
	if err := validateCases(cases); err == nil {
		t.Fatal("validateCases accepted duplicate IDs")
	}
}
