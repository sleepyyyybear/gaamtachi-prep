package classifier

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Pipeline manages the cascade: Structural Gating -> Classical NLP -> Dual-BERT (Gray Zone).
type Pipeline struct {
	Runner *Runner
	Scorer *LexiconScorer
	Logf   func(format string, args ...any)
}

func NewPipeline() (*Pipeline, error) {
	r, err := NewRunner()
	if err != nil {
		// Runner might be nil if python isn't installed; cascade will run without BERT fallback
		r = nil
	}
	return &Pipeline{
		Runner: r,
		Scorer: NewLexiconScorer(),
	}, nil
}

type TriageSummary struct {
	TotalEvaluated    int
	StructuralRejects int
	FastPassClassical int
	FastRejectAdmin   int
	GrayZoneCount     int
	BertApproved      int
	BertRejected      int
	TotalApproved     int
	Duration          time.Duration
}

// RunCascade processes a directory of Markdown documents through the multi-stage cascade.
func (p *Pipeline) RunCascade(ctx context.Context, inputDir, outputDir string, out io.Writer) (*TriageSummary, error) {
	start := time.Now()
	summary := &TriageSummary{}

	if err := os.MkdirAll(outputDir, 0o755); err != nil {
		return nil, err
	}

	rawFiles, _ := filepath.Glob(filepath.Join(inputDir, "*.raw"))
	mdFiles, _ := filepath.Glob(filepath.Join(inputDir, "*.md"))
	files := append(rawFiles, mdFiles...)
	summary.TotalEvaluated = len(files)

	fmt.Fprintf(out, "=== STAGE 1 & 2: Structural Gating & Classical NLP Triage ===\n")
	fmt.Fprintf(out, "Evaluating %d documents...\n", len(files))

	tempGrayDir, err := os.MkdirTemp("", "triage_gray_in_*")
	if err != nil {
		return nil, err
	}
	tempGrayOut, err := os.MkdirTemp("", "triage_gray_out_*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tempGrayDir)
	defer os.RemoveAll(tempGrayOut)

	var grayFiles []string

	for _, f := range files {
		contentBytes, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		content := string(contentBytes)
		base := filepath.Base(f)

		title, lang, fm, body, lead := ExtractLead(content)
		_ = title

		// Stage 1: Structural Gates
		if IsIndexPage(body) {
			summary.StructuralRejects++
			continue
		}
		if len(lead) < 50 {
			summary.StructuralRejects++
			continue
		}

		// Stage 2: Classical NLP Lexicon Scoring
		score, clin, admin := p.Scorer.Score(lead, lang)

		// High-confidence clinical pass:
		// 1. Strong clinical terms with zero administrative terms (clin >= 2 && admin == 0)
		// 2. High clinical dominance ratio (score >= 0.70 && clin >= 3)
		if (clin >= 2 && admin == 0) || (score >= 0.70 && clin >= 3) {
			summary.FastPassClassical++
			cleanedBody := CleanBoilerplate(body)
			cleanedDoc := fm + cleanedBody + "\n"
			outName := strings.TrimSuffix(base, filepath.Ext(base)) + ".md"
			_ = os.WriteFile(filepath.Join(outputDir, outName), []byte(cleanedDoc), 0o644)
			continue
		}

		// High-confidence administrative reject:
		// 1. Administrative terms with zero clinical terms (admin >= 1 && clin == 0)
		// 2. Heavy administrative dominance (admin >= 2 && score <= 0.20)
		// 3. Strong administrative ratio (score <= 0.35 && admin >= 3 && clin <= 1)
		if (admin >= 1 && clin == 0) || (score <= 0.20 && admin >= 2) || (score <= 0.35 && admin >= 3 && clin <= 1) {
			summary.FastRejectAdmin++
			continue
		}

		// Ambiguous or borderline -> Gray Zone for Dual-BERT verification
		summary.GrayZoneCount++
		grayFiles = append(grayFiles, f)
		_ = os.WriteFile(filepath.Join(tempGrayDir, base), contentBytes, 0o644)
	}

	fmt.Fprintf(out, "Stage 1 & 2 Complete:\n")
	fmt.Fprintf(out, "  - Fast Approved (Classical NLP): %d\n", summary.FastPassClassical)
	fmt.Fprintf(out, "  - Fast Rejected (Structural Index/Short): %d\n", summary.StructuralRejects)
	fmt.Fprintf(out, "  - Fast Rejected (Classical Administrative): %d\n", summary.FastRejectAdmin)
	fmt.Fprintf(out, "  - Gray Zone (Requiring Dual-BERT): %d\n\n", summary.GrayZoneCount)

	// Stage 3: Dual-BERT Semantic Verification on Gray Zone only
	if summary.GrayZoneCount > 0 && p.Runner != nil {
		fmt.Fprintf(out, "=== STAGE 3: Dual-BERT Verification on %d Gray Zone Documents ===\n", summary.GrayZoneCount)
		err := p.Runner.Run(ctx, tempGrayDir, tempGrayOut, out)
		if err != nil {
			fmt.Fprintf(out, "Warning: Dual-BERT verification error: %v\n", err)
		} else {
			// Copy approved gray zone files to outputDir
			bertApprovedFiles, _ := filepath.Glob(filepath.Join(tempGrayOut, "*.md"))
			summary.BertApproved = len(bertApprovedFiles)
			summary.BertRejected = summary.GrayZoneCount - summary.BertApproved

			for _, bf := range bertApprovedFiles {
				bContent, err := os.ReadFile(bf)
				if err == nil {
					_ = os.WriteFile(filepath.Join(outputDir, filepath.Base(bf)), bContent, 0o644)
				}
			}
		}
	} else if summary.GrayZoneCount > 0 && p.Runner == nil {
		fmt.Fprintf(out, "Dual-BERT runner not available; keeping confident classical passes only.\n")
	}

	summary.TotalApproved = summary.FastPassClassical + summary.BertApproved
	summary.Duration = time.Since(start)

	fmt.Fprintf(out, "\n=== CASCADE TRIAGE COMPLETE (Finished in %v) ===\n", summary.Duration)
	fmt.Fprintf(out, "Total Evaluated:       %d\n", summary.TotalEvaluated)
	fmt.Fprintf(out, "Total Approved Clean:  %d (Classical: %d, Dual-BERT: %d)\n", summary.TotalApproved, summary.FastPassClassical, summary.BertApproved)
	fmt.Fprintf(out, "Total Rejected:        %d (Structural: %d, Admin Lexicon: %d, BERT Rejected: %d)\n",
		summary.StructuralRejects+summary.FastRejectAdmin+summary.BertRejected,
		summary.StructuralRejects, summary.FastRejectAdmin, summary.BertRejected)

	return summary, nil
}
