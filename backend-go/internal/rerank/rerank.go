package rerank

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sort"
	"time"

	"github.com/gaamtachi/advisor/internal/advisor"
)

// HTTPReranker calls a rerank endpoint directly: Genkit has no rerank action, and both providers
// use plain JSON over HTTP.
//
//	nvidia: POST {model, query:{text}, passages:[{text}]}   -> {rankings:[{index, logit}]}
//	cohere: POST {model, query, documents:[...], top_n}     -> {results:[{index, relevance_score}]}
//	        (OpenRouter's /api/v1/rerank uses this shape)
type HTTPReranker struct {
	URL, APIKey, Model, Style string
	Client                    *http.Client
}

func (r *HTTPReranker) Rerank(ctx context.Context, query string, texts []string, topN int) ([]advisor.Ranked, error) {
	var body any
	switch r.Style {
	case "cohere":
		body = map[string]any{"model": r.Model, "query": query, "documents": texts, "top_n": topN}
	default:
		ps := make([]map[string]string, len(texts))
		for i, t := range texts {
			ps[i] = map[string]string{"text": t}
		}
		body = map[string]any{"model": r.Model, "query": map[string]string{"text": query}, "passages": ps}
	}
	raw, err := json.Marshal(body)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, r.URL, bytes.NewReader(raw))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Authorization", "Bearer "+r.APIKey)
	client := r.Client
	if client == nil {
		client = &http.Client{Timeout: 10 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("rerank: status %d", resp.StatusCode) // never the body
	}
	return parseRanking(r.Style, data, len(texts), topN)
}

func parseRanking(style string, data []byte, n, topN int) ([]advisor.Ranked, error) {
	var out []advisor.Ranked
	if style == "cohere" {
		var d struct {
			Results []struct {
				Index int     `json:"index"`
				Score float64 `json:"relevance_score"`
			} `json:"results"`
		}
		if err := json.Unmarshal(data, &d); err != nil {
			return nil, err
		}
		for _, x := range d.Results {
			out = append(out, advisor.Ranked{Index: x.Index, Score: x.Score})
		}
	} else {
		var d struct {
			Rankings []struct {
				Index int     `json:"index"`
				Logit float64 `json:"logit"`
			} `json:"rankings"`
		}
		if err := json.Unmarshal(data, &d); err != nil {
			return nil, err
		}
		for _, x := range d.Rankings {
			out = append(out, advisor.Ranked{Index: x.Index, Score: x.Logit})
		}
	}
	valid := out[:0]
	for _, x := range out {
		if x.Index >= 0 && x.Index < n {
			valid = append(valid, x)
		}
	}
	if len(valid) == 0 {
		return nil, errors.New("rerank: empty result")
	}
	sort.SliceStable(valid, func(i, j int) bool { return valid[i].Score > valid[j].Score })
	if len(valid) > topN {
		valid = valid[:topN]
	}
	return valid, nil
}
