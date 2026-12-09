package flows_test

import (
	"context"
	"errors"
	"testing"

	"github.com/firebase/genkit/go/genkit"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/flows"
	"github.com/gaamtachi/advisor/internal/sparse"
)

func TestAskMapsPipelineOutcomesAcrossFlow(t *testing.T) {
	tests := []struct {
		name          string
		pipeline      *advisor.Pipeline
		wantAnswer    string
		wantCitations int
		wantErr       error
	}{
		{
			name: "success",
			pipeline: pipelineWith(searchStub{passages: []advisor.Passage{{
				ID: "passage-1", Title: "Clinical guide", Version: "2025", Language: "en", DocType: "guideline", Text: "Persistent headache care guidance.",
			}}}, generationStub{output: advisor.Advice{Answer: "Follow the clinical guidance for a persistent headache.", Used: []int{1}}}),
			wantAnswer:    "Follow the clinical guidance for a persistent headache.",
			wantCitations: 1,
		},
		{
			name:          "no evidence",
			pipeline:      pipelineWith(searchStub{}, generationStub{}),
			wantAnswer:    advisor.NoEvidenceResponse("en").Answer,
			wantCitations: 0,
		},
		{
			name: "unavailable",
			pipeline: &advisor.Pipeline{
				Embed:  embedStub{err: errors.New("mock embedding failure")},
				Search: searchStub{}, Generate: generationStub{}, RetrieveK: 5, TopN: 1,
			},
			wantErr: advisor.ErrUnavailable,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			ctx := context.Background()
			ask := flows.Define(genkit.Init(ctx), tt.pipeline)
			output, err := ask.Ask(ctx, advisor.AskInput{Question: "headache care", Language: "en"})
			if tt.wantErr != nil {
				if !errors.Is(err, tt.wantErr) {
					t.Fatalf("flow error = %v, want %v", err, tt.wantErr)
				}
				return
			}
			if err != nil {
				t.Fatalf("flow ask: %v", err)
			}
			if output.Answer != tt.wantAnswer {
				t.Fatalf("flow answer = %q, want %q", output.Answer, tt.wantAnswer)
			}
			if len(output.Citations) != tt.wantCitations {
				t.Fatalf("flow citations = %+v, want %d citations", output.Citations, tt.wantCitations)
			}
			if tt.wantCitations == 1 && output.Citations[0].Title != "Clinical guide" {
				t.Fatalf("flow citations = %+v, want citation to Clinical guide", output.Citations)
			}
		})
	}
}

func pipelineWith(searcher searchStub, generator generationStub) *advisor.Pipeline {
	return &advisor.Pipeline{
		Embed: embedStub{}, Search: searcher, Generate: generator,
		RetrieveK: 5, TopN: 1, MinCandidates: 1,
	}
}

type embedStub struct{ err error }

func (e embedStub) EmbedQuery(context.Context, string) ([]float32, error) {
	return []float32{0.1, 0.2}, e.err
}

type searchStub struct {
	passages []advisor.Passage
	err      error
}

func (s searchStub) Search(_ context.Context, _ []float32, _ sparse.Vector, _ string, docTypes []string, _ int) ([]advisor.Passage, error) {
	if s.err != nil {
		return nil, s.err
	}
	if len(docTypes) == 1 && docTypes[0] == "guideline" {
		return s.passages, nil
	}
	return nil, nil
}

type generationStub struct{ output advisor.Advice }

func (g generationStub) Generate(context.Context, advisor.GenInput) (advisor.Advice, error) {
	return g.output, nil
}
