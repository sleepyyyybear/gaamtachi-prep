package testkit

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

type GeminiRequest struct {
	Path string
	Body map[string]any
}

type GeminiStub struct {
	server *httptest.Server

	mu          sync.Mutex
	requests    []GeminiRequest
	responses   []string
	embedding   []float32
	generationN int
}

func NewGeminiStub(t *testing.T, embedding []float32, responses ...string) *GeminiStub {
	t.Helper()
	stub := &GeminiStub{
		responses: append([]string(nil), responses...),
		embedding: append([]float32(nil), embedding...),
	}
	stub.server = httptest.NewServer(http.HandlerFunc(stub.handle))
	t.Cleanup(stub.server.Close)
	return stub
}

func (s *GeminiStub) BaseURL() string { return s.server.URL }

func (s *GeminiStub) Requests() []GeminiRequest {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := make([]GeminiRequest, len(s.requests))
	for i, request := range s.requests {
		body := make(map[string]any, len(request.Body))
		for key, value := range request.Body {
			body[key] = value
		}
		out[i] = GeminiRequest{Path: request.Path, Body: body}
	}
	return out
}

func (s *GeminiStub) handle(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var body map[string]any
	if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
		http.Error(w, "invalid JSON request", http.StatusBadRequest)
		return
	}
	s.mu.Lock()
	s.requests = append(s.requests, GeminiRequest{Path: r.URL.Path, Body: body})
	if strings.Contains(r.URL.Path, ":generateContent") {
		responseIndex := s.generationN
		s.generationN++
		if responseIndex >= len(s.responses) {
			responseIndex = len(s.responses) - 1
		}
		text := "{}"
		if responseIndex >= 0 {
			text = s.responses[responseIndex]
		}
		s.mu.Unlock()
		writeJSON(w, map[string]any{
			"candidates": []any{map[string]any{
				"content":      map[string]any{"role": "model", "parts": []any{map[string]any{"text": text}}},
				"finishReason": "STOP",
			}},
			"usageMetadata": map[string]any{"promptTokenCount": 1, "candidatesTokenCount": 1, "totalTokenCount": 2},
		})
		return
	}
	vector := append([]float32(nil), s.embedding...)
	s.mu.Unlock()
	embedding := map[string]any{"values": vector}
	if strings.Contains(r.URL.Path, ":batchEmbedContents") {
		count := 1
		if requests, ok := body["requests"].([]any); ok && len(requests) > 0 {
			count = len(requests)
		}
		embeddings := make([]any, count)
		for i := range embeddings {
			embeddings[i] = embedding
		}
		writeJSON(w, map[string]any{"embeddings": embeddings})
		return
	}
	writeJSON(w, map[string]any{"embedding": embedding})
}
