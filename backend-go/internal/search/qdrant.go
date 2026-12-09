// Package search is the Qdrant side: one collection with a dense vector ("dense") and a sparse
// vector ("sparse", IDF modifier). A query runs both as prefetches and fuses them with
// reciprocal rank fusion inside Qdrant (Query API), so one round trip gives the hybrid result the
// ai-chatbot built by hand with its vector + BM25 + RRF nodes.
//
// Written against github.com/qdrant/go-client (read from source, not compiled here).
package search

import (
	"context"

	"github.com/qdrant/go-client/qdrant"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/sparse"
)

const (
	denseName  = "dense"
	sparseName = "sparse"
)

type Index struct {
	c          *qdrant.Client
	collection string
}

type Config struct {
	Host, APIKey, Collection string
	Port                     int
	TLS                      bool
}

func New(cfg Config) (*Index, error) {
	c, err := qdrant.NewClient(&qdrant.Config{Host: cfg.Host, Port: cfg.Port, APIKey: cfg.APIKey, UseTLS: cfg.TLS})
	if err != nil {
		return nil, err
	}
	return &Index{c: c, collection: cfg.Collection}, nil
}

func (i *Index) Close() error { return i.c.Close() }

func (i *Index) Ping(ctx context.Context) error {
	_, err := i.c.HealthCheck(ctx)
	return err
}

func u64(n int) *uint64    { v := uint64(n); return &v }
func str(s string) *string { return &s }

// Search implements advisor.Searcher: dense and sparse prefetches fused with RRF.
func (i *Index) Search(ctx context.Context, dense []float32, sp sparse.Vector, language string, docTypes []string, k int) ([]advisor.Passage, error) {
	var must []*qdrant.Condition
	if language != "" {
		must = append(must, qdrant.NewMatch("language", language))
	}
	if len(docTypes) > 0 {
		hasGuideline := false
		for _, dt := range docTypes {
			if dt == "guideline" {
				hasGuideline = true
				break
			}
		}
		if hasGuideline {
			must = append(must, qdrant.NewFilterAsCondition(&qdrant.Filter{
				Should: []*qdrant.Condition{
					qdrant.NewMatchKeywords("doc_type", docTypes...),
					qdrant.NewIsEmpty("doc_type"),
				},
			}))
		} else {
			must = append(must, qdrant.NewMatchKeywords("doc_type", docTypes...))
		}
	}
	var filter *qdrant.Filter
	if len(must) > 0 {
		filter = &qdrant.Filter{Must: must}
	}
	prefetch := []*qdrant.PrefetchQuery{{
		Query: qdrant.NewQueryDense(dense), Using: str(denseName), Limit: u64(k), Filter: filter,
	}}
	if !sp.Empty() { // an empty sparse query is an error in Qdrant
		prefetch = append(prefetch, &qdrant.PrefetchQuery{
			Query: qdrant.NewQuerySparse(sp.Indices, sp.Values), Using: str(sparseName), Limit: u64(k), Filter: filter,
		})
	}
	req := &qdrant.QueryPoints{
		CollectionName: i.collection,
		Prefetch:       prefetch,
		Query:          qdrant.NewQueryFusion(qdrant.Fusion_RRF),
		Limit:          u64(k),
		WithPayload:    qdrant.NewWithPayload(true),
	}
	res, err := i.c.Query(ctx, req)
	if err != nil {
		return nil, err
	}
	out := make([]advisor.Passage, 0, len(res))
	for _, p := range res {
		dt := p.Payload["doc_type"].GetStringValue()
		if dt == "" {
			dt = "guideline"
		}
		out = append(out, advisor.Passage{
			ID:         p.GetId().GetUuid(),
			DocumentID: p.Payload["document_id"].GetStringValue(),
			Title:      p.Payload["title"].GetStringValue(),
			Version:    p.Payload["version"].GetStringValue(),
			Language:   p.Payload["language"].GetStringValue(),
			DocType:    dt,
			Text:       p.Payload["text"].GetStringValue(),
			Score:      float64(p.GetScore()),
		})
	}
	return out, nil
}
