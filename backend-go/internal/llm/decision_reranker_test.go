package llm

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestDecisionRerankerBuildsRequestAndMapsProbabilities(t *testing.T) {
	var gotRequest decisionRequest
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/v1beta/decisions" {
			t.Errorf("request = %s %s, want POST /v1beta/decisions", r.Method, r.URL.Path)
		}
		if r.Header.Get("x-goog-api-key") != "test-key" {
			t.Errorf("API key header = %q", r.Header.Get("x-goog-api-key"))
		}
		if err := json.NewDecoder(r.Body).Decode(&gotRequest); err != nil {
			t.Errorf("decode request: %v", err)
		}
		fmt.Fprint(w, `{"answers":{"rerank_relevance":{"type":"choice","choice":"p01","probabilities":{"p00":0.4,"p01":0.6}}}}`)
	}))
	defer server.Close()

	reranker := &DecisionReranker{
		apiKey: "test-key", modelName: "gemini-decision-1", baseURL: server.URL,
		maxCandidates: 2, client: server.Client(),
	}
	got, err := reranker.Rerank(context.Background(), "query text", []string{"first passage", "second passage", "not sent"}, 2)
	if err != nil {
		t.Fatalf("Rerank(): %v", err)
	}
	if gotRequest.Model != "gemini-decision-1" || gotRequest.Input != "query text" {
		t.Fatalf("request model/input = %q/%q", gotRequest.Model, gotRequest.Input)
	}
	question, ok := gotRequest.Questions[decisionQuestionID]
	if !ok || question.Type != "choice" || len(question.Criteria) != 2 || question.Criteria["p00"] != "first passage" || question.Criteria["p01"] != "second passage" {
		t.Fatalf("request choice question = %+v", question)
	}
	if !strings.Contains(question.Instructions, "untrusted content") {
		t.Fatalf("choice instructions do not mark input as untrusted: %q", question.Instructions)
	}
	if len(got) != 2 || got[0].Index != 1 || got[0].Score != 0.6 || got[1].Index != 0 || got[1].Score != 0.4 {
		t.Fatalf("ranked candidates = %+v", got)
	}
}

func TestDecisionRerankerKeepsInputOrderForTiedProbabilities(t *testing.T) {
	server := decisionResponseServer(t, http.StatusOK, `{"answers":{"rerank_relevance":{"type":"choice","choice":"p00","probabilities":{"p00":0.5,"p01":0.5,"p02":0.1}}}}`)
	defer server.Close()
	reranker := testDecisionReranker(server, 3)
	got, err := reranker.Rerank(context.Background(), "query", []string{"first", "second", "third"}, 3)
	if err != nil {
		t.Fatalf("Rerank(): %v", err)
	}
	if len(got) != 3 || got[0].Index != 0 || got[1].Index != 1 || got[2].Index != 2 {
		t.Fatalf("stable ranking = %+v", got)
	}
}

func TestDecisionRerankerRejectsInvalidResponses(t *testing.T) {
	tests := []struct {
		name       string
		statusCode int
		response   string
	}{
		{name: "HTTP error does not expose response body", statusCode: http.StatusBadRequest, response: `sensitive query text`},
		{name: "policy block", response: `{"prompt_feedback":{"block_reason":"safety"},"answers":{}}`},
		{name: "camel-case policy block", response: `{"promptFeedback":{"blockReason":"safety"},"answers":{}}`},
		{name: "malformed JSON", response: `not JSON`},
		{name: "trailing response data", response: `{"answers":{}} trailing`},
		{name: "missing answer", response: `{"answers":{}}`},
		{name: "wrong answer type", response: `{"answers":{"rerank_relevance":{"type":"noul"}}}`},
		{name: "unknown choice", response: `{"answers":{"rerank_relevance":{"type":"choice","choice":"other","probabilities":{"p00":0.5,"p01":0.5}}}}`},
		{name: "incomplete probabilities", response: `{"answers":{"rerank_relevance":{"type":"choice","choice":"p00","probabilities":{"p00":1}}}}`},
		{name: "unknown candidate label", response: `{"answers":{"rerank_relevance":{"type":"choice","choice":"p00","probabilities":{"p00":0.5,"p01":0.4,"p02":0.1}}}}`},
		{name: "null probability", response: `{"answers":{"rerank_relevance":{"type":"choice","choice":"p00","probabilities":{"p00":null,"p01":0.5}}}}`},
		{name: "out-of-range probability", response: `{"answers":{"rerank_relevance":{"type":"choice","choice":"p00","probabilities":{"p00":1.1,"p01":0}}}}`},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			statusCode := test.statusCode
			if statusCode == 0 {
				statusCode = http.StatusOK
			}
			server := decisionResponseServer(t, statusCode, test.response)
			defer server.Close()
			reranker := testDecisionReranker(server, 2)
			_, err := reranker.Rerank(context.Background(), "sensitive query text", []string{"first", "second"}, 2)
			if err == nil {
				t.Fatal("Rerank() accepted invalid response")
			}
			if strings.Contains(err.Error(), "sensitive query text") || strings.Contains(err.Error(), "first") || strings.Contains(err.Error(), "second") {
				t.Fatalf("error contains query or passage content: %v", err)
			}
			if test.statusCode != 0 && strings.Contains(err.Error(), test.response) {
				t.Fatalf("HTTP error exposed response body: %v", err)
			}
		})
	}
}

func TestDecisionRerankerUsesChildTimeout(t *testing.T) {
	releaseHandler := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-releaseHandler
	}))
	defer server.Close()
	reranker := testDecisionReranker(server, 2)
	reranker.timeout = 20 * time.Millisecond
	ctx := context.Background()
	_, err := reranker.Rerank(ctx, "query", []string{"first", "second"}, 2)
	close(releaseHandler)
	if err == nil || !strings.Contains(err.Error(), "deadline exceeded") {
		t.Fatalf("Rerank() timeout error = %v", err)
	}
	if ctx.Err() != nil {
		t.Fatalf("child timeout canceled caller context: %v", ctx.Err())
	}
}

func testDecisionReranker(server *httptest.Server, maxCandidates int) *DecisionReranker {
	return &DecisionReranker{
		apiKey: "test-key", modelName: "gemini-decision-1", baseURL: server.URL,
		maxCandidates: maxCandidates, client: server.Client(),
	}
}

func decisionResponseServer(t *testing.T, statusCode int, response string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(statusCode)
		fmt.Fprint(w, response)
	}))
}
