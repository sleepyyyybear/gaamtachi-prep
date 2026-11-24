// Package search is the Qdrant side: one collection with a dense vector ("dense") and a sparse
// vector ("sparse", IDF modifier). A query runs both as prefetches and fuses them with
// reciprocal rank fusion inside Qdrant (Query API), so one round trip gives the hybrid result the
// ai-chatbot built by hand with its vector + BM25 + RRF nodes.
//
// Written against github.com/qdrant/go-client (read from source, not compiled here).
package search

import (
	"context"
	"fmt"

	"github.com/qdrant/go-client/qdrant"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/corpus"
	"github.com/gaamtachi/advisor/internal/sparse"
)

const (
	denseName  = "dense"
	sparseName = "sparse"
)

type Index struct {
	c          *qdrant.Client
	collection string
	dim        uint64
}

type Config struct {
	Host, APIKey, Collection string
	Port, Dim                int
	TLS                      bool
}

func New(cfg Config) (*Index, error) {
	c, err := qdrant.NewClient(&qdrant.Config{Host: cfg.Host, Port: cfg.Port, APIKey: cfg.APIKey, UseTLS: cfg.TLS})
	if err != nil {
		return nil, err
	}
	return &Index{c: c, collection: cfg.Collection, dim: uint64(cfg.Dim)}, nil
}

func (i *Index) Close() error { return i.c.Close() }

func (i *Index) Ping(ctx context.Context) error {
	_, err := i.c.HealthCheck(ctx)
	return err
}

// Ensure creates the collection and the payload indexes if they are missing.
func (i *Index) Ensure(ctx context.Context) error {
	ok, err := i.c.CollectionExists(ctx, i.collection)
	if err != nil {
		return err
	}
	if !ok {
		err = i.c.CreateCollection(ctx, &qdrant.CreateCollection{
			CollectionName: i.collection,
			VectorsConfig: qdrant.NewVectorsConfigMap(map[string]*qdrant.VectorParams{
				denseName: {Size: i.dim, Distance: qdrant.Distance_Cosine},
			}),
			SparseVectorsConfig: qdrant.NewSparseVectorsConfig(map[string]*qdrant.SparseVectorParams{
				sparseName: {Modifier: qdrant.Modifier_Idf.Enum()},
			}),
		})
		if err != nil {
			return err
		}
	}
	info, err := i.c.GetCollectionInfo(ctx, i.collection)
	if err != nil {
		return err
	}
	schema := info.GetPayloadSchema()
	for _, field := range []string{"language", "document_id", "doc_type"} {
		if _, exists := schema[field]; !exists {
			ft := qdrant.FieldType_FieldTypeKeyword
			if _, err := i.c.CreateFieldIndex(ctx, &qdrant.CreateFieldIndexCollection{
				CollectionName: i.collection, FieldName: field, FieldType: &ft,
			}); err != nil {
				return err
			}
		}
	}
	return nil
}

func (i *Index) Upsert(ctx context.Context, chunks []corpus.Chunk) error {
	if len(chunks) == 0 {
		return nil
	}
	wait := true
	points := make([]*qdrant.PointStruct, 0, len(chunks))
	for _, c := range chunks {
		if uint64(len(c.Dense)) != i.dim {
			return fmt.Errorf("chunk %s: vector has %d dimensions, collection has %d", c.ID, len(c.Dense), i.dim)
		}
		sp := sparse.Document(c.Title + " " + c.Text)
		points = append(points, &qdrant.PointStruct{
			Id: qdrant.NewIDUUID(c.ID),
			Vectors: qdrant.NewVectorsMap(map[string]*qdrant.Vector{
				denseName:  qdrant.NewVectorDense(c.Dense),
				sparseName: qdrant.NewVectorSparse(sp.Indices, sp.Values),
			}),
			Payload: qdrant.NewValueMap(map[string]any{
				"document_id": c.DocumentID, "title": c.Title, "version": c.Version,
				"language": c.Language, "text": c.Text, "doc_type": c.DocType,
			}),
		})
	}
	_, err := i.c.Upsert(ctx, &qdrant.UpsertPoints{CollectionName: i.collection, Wait: &wait, Points: points})
	return err
}

// DeleteDocument removes every point of one document (before it is re-ingested).
func (i *Index) DeleteDocument(ctx context.Context, documentID string) error {
	wait := true
	_, err := i.c.Delete(ctx, &qdrant.DeletePoints{
		CollectionName: i.collection, Wait: &wait,
		Points: qdrant.NewPointsSelectorFilter(&qdrant.Filter{
			Must: []*qdrant.Condition{qdrant.NewMatch("document_id", documentID)},
		}),
	})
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
			ID:       p.GetId().GetUuid(),
			Title:    p.Payload["title"].GetStringValue(),
			Version:  p.Payload["version"].GetStringValue(),
			Language: p.Payload["language"].GetStringValue(),
			DocType:  dt,
			Text:     p.Payload["text"].GetStringValue(),
			Score:    float64(p.GetScore()),
		})
	}
	return out, nil
}
