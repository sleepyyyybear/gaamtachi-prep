package testkit

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"sync"
	"testing"
)

type OpenAIStub struct {
	server *httptest.Server

	mu                sync.Mutex
	chatResponses     []string
	chatRequests      []map[string]any
	embeddingRequests []map[string]any
	embedding         []float32
}

func NewOpenAIStub(t *testing.T, embedding []float32, chatResponses ...string) *OpenAIStub {
	t.Helper()
	stub := &OpenAIStub{
		chatResponses: append([]string(nil), chatResponses...),
		embedding:     append([]float32(nil), embedding...),
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/chat/completions", stub.chatCompletions)
	mux.HandleFunc("/v1/embeddings", stub.embeddings)
	stub.server = httptest.NewServer(mux)
	t.Cleanup(stub.server.Close)
	return stub
}

func (s *OpenAIStub) BaseURL() string { return s.server.URL + "/v1" }

func (s *OpenAIStub) ChatRequests() []map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	return copyRequests(s.chatRequests)
}

func (s *OpenAIStub) EmbeddingRequests() []map[string]any {
	s.mu.Lock()
	defer s.mu.Unlock()
	return copyRequests(s.embeddingRequests)
}

func (s *OpenAIStub) chatCompletions(w http.ResponseWriter, r *http.Request) {
	request, ok := decodeRequest(w, r)
	if !ok {
		return
	}
	s.mu.Lock()
	s.chatRequests = append(s.chatRequests, request)
	responseIndex := len(s.chatRequests) - 1
	content := "{}"
	if len(s.chatResponses) > 0 {
		if responseIndex >= len(s.chatResponses) {
			responseIndex = len(s.chatResponses) - 1
		}
		content = s.chatResponses[responseIndex]
	}
	s.mu.Unlock()
	model, _ := request["model"].(string)
	writeJSON(w, map[string]any{
		"id": "chatcmpl-test", "object": "chat.completion", "created": 1, "model": model,
		"choices": []any{map[string]any{
			"index": 0, "message": map[string]any{"role": "assistant", "content": content}, "finish_reason": "stop",
		}},
		"usage": map[string]any{"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
	})
}

func (s *OpenAIStub) embeddings(w http.ResponseWriter, r *http.Request) {
	request, ok := decodeRequest(w, r)
	if !ok {
		return
	}
	s.mu.Lock()
	s.embeddingRequests = append(s.embeddingRequests, request)
	vector := append([]float32(nil), s.embedding...)
	s.mu.Unlock()
	count := 1
	if input, ok := request["input"].([]any); ok {
		count = len(input)
	}
	data := make([]any, count)
	for i := range data {
		data[i] = map[string]any{"object": "embedding", "index": i, "embedding": vector}
	}
	model, _ := request["model"].(string)
	writeJSON(w, map[string]any{
		"object": "list", "data": data, "model": model,
		"usage": map[string]any{"prompt_tokens": count, "total_tokens": count},
	})
}

func decodeRequest(w http.ResponseWriter, r *http.Request) (map[string]any, bool) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return nil, false
	}
	var request map[string]any
	if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
		http.Error(w, "invalid JSON request", http.StatusBadRequest)
		return nil, false
	}
	return request, true
}

func writeJSON(w http.ResponseWriter, body any) {
	w.Header().Set("Content-Type", "application/json")
	if err := json.NewEncoder(w).Encode(body); err != nil {
		http.Error(w, "encode response", http.StatusInternalServerError)
	}
}

func copyRequests(in []map[string]any) []map[string]any {
	out := make([]map[string]any, len(in))
	for i, request := range in {
		out[i] = make(map[string]any, len(request))
		for key, value := range request {
			out[i][key] = value
		}
	}
	return out
}
