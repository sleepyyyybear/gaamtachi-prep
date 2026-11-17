package advisor

import "context"

// Stage names sent to the phone while a question is being answered. They say what is happening,
// never anything about the question or the passages.
const (
	StageUnderstanding = "understanding"
	StageSearching     = "searching"
	StageRanking       = "ranking"
	StageWriting       = "writing"
	StageChecking      = "checking" // the first answer failed the guard; a second attempt is running
)

type progressKey struct{}

// WithProgress returns a context whose pipeline run reports stages to fn. fn must be quick and
// must not block; it is called from the pipeline's goroutine.
func WithProgress(ctx context.Context, fn func(stage string)) context.Context {
	return context.WithValue(ctx, progressKey{}, fn)
}

// Report tells the progress listener, if any, that a stage has started.
func Report(ctx context.Context, stage string) {
	if fn, ok := ctx.Value(progressKey{}).(func(string)); ok && fn != nil {
		fn(stage)
	}
}
