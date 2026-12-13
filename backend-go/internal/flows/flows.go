// Package flows registers the pipeline as a Genkit flow so each question runs as one traced unit
// (visible in the Dev UI during development; no exporter is attached in production).
package flows

import (
	"context"
	"errors"

	"github.com/firebase/genkit/go/core"
	"github.com/firebase/genkit/go/genkit"

	"github.com/gaamtachi/advisor/internal/advisor"
)

// Result carries expected outcomes as data, so they survive the flow boundary without relying on
// how Genkit wraps returned errors.
type Result struct {
	Output      advisor.AskOutput
	NoEvidence  bool
	Unavailable bool
}

// Ask is the flow wrapper around advisor.Pipeline. It implements httpapi.Asker.
type Ask struct {
	flow *core.Flow[advisor.AskInput, Result, struct{}]
}

func Define(g *genkit.Genkit, p *advisor.Pipeline) *Ask {
	return &Ask{flow: genkit.DefineFlow(g, "advisorAsk",
		func(ctx context.Context, in advisor.AskInput) (Result, error) {
			out, err := p.Ask(ctx, in)
			switch {
			case err == nil:
				return Result{Output: out}, nil
			case errors.Is(err, advisor.ErrNoEvidence):
				return Result{Output: advisor.AskOutput{Citations: []advisor.Citation{}}, NoEvidence: true}, nil
			default:
				return Result{Output: advisor.AskOutput{Citations: []advisor.Citation{}}, Unavailable: true}, nil
			}
		})}
}

func (a *Ask) Ask(ctx context.Context, in advisor.AskInput) (advisor.AskOutput, error) {
	if in.Conversation == nil {
		in.Conversation = []advisor.ConversationTurn{}
	}
	r, err := a.flow.Run(ctx, in)
	switch {
	case err != nil:
		return advisor.AskOutput{}, advisor.ErrUnavailable
	case r.NoEvidence:
		return advisor.NoEvidenceResponse(in.Language), nil
	case r.Unavailable:
		return advisor.AskOutput{}, advisor.ErrUnavailable
	}
	return r.Output, nil
}
