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

	"github.com/gaamtachi/advisor/internal/advisor"
)

func TestDecisionClassifierMapsClosedSetCategories(t *testing.T) {
	for _, option := range decisionCategories {
		t.Run(string(option.category), func(t *testing.T) {
			var received decisionRequest
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.Method != http.MethodPost || r.URL.Path != "/v1beta/decisions" {
					t.Errorf("request = %s %s, want POST /v1beta/decisions", r.Method, r.URL.Path)
				}
				if r.Header.Get("x-goog-api-key") != "test-key" {
					t.Errorf("API key header = %q", r.Header.Get("x-goog-api-key"))
				}
				if err := json.NewDecoder(r.Body).Decode(&received); err != nil {
					t.Errorf("decode request: %v", err)
				}
				fmt.Fprint(w, decisionClassifierResponse(option.label))
			}))
			defer server.Close()

			classifier := testDecisionClassifier(server)
			got, err := classifier.Classify(context.Background(), "How do I use this app?")
			if err != nil {
				t.Fatalf("Classify(): %v", err)
			}
			if got != option.category || !got.Valid() {
				t.Fatalf("category = %q, want %q", got, option.category)
			}
			if received.Model != "gemini-decision-1" || received.Input != "How do I use this app?" {
				t.Fatalf("request model/input = %q/%q", received.Model, received.Input)
			}
			question, ok := received.Questions[classificationQuestionID]
			if !ok || question.Type != "choice" || len(question.Criteria) != len(decisionCategories) {
				t.Fatalf("classification question = %+v", question)
			}
			if !strings.Contains(question.Instructions, "untrusted content") {
				t.Fatalf("instructions do not mark input as untrusted: %q", question.Instructions)
			}
			for _, expected := range decisionCategories {
				if description, ok := question.Criteria[expected.label]; !ok || description == "" {
					t.Errorf("criteria missing category label %q", expected.label)
				}
			}
			if _, ok := received.Questions[decisionQuestionID]; ok {
				t.Fatal("classifier used reranker question ID")
			}
		})
	}
}

func TestDecisionClassifierFailsClosedOnInvalidResponses(t *testing.T) {
	unknownProbability := strings.Replace(decisionClassifierResponse("c00"), `"c06":0.14285714285714285`, `"c99":0.14285714285714285`, 1)
	tests := []struct {
		name       string
		statusCode int
		response   string
	}{
		{name: "HTTP error does not expose body", statusCode: http.StatusBadRequest, response: `sensitive question text`},
		{name: "policy block", response: `{"prompt_feedback":{"block_reason":"safety"},"answers":{}}`},
		{name: "malformed JSON", response: `not JSON`},
		{name: "missing answer", response: `{"answers":{}}`},
		{name: "wrong answer type", response: `{"answers":{"advisor_intent":{"type":"noul","choice":"c00"}}}`},
		{name: "unknown category", response: decisionClassifierResponse("unknown")},
		{name: "incomplete probabilities", response: `{"answers":{"advisor_intent":{"type":"choice","choice":"c00","probabilities":{"c00":1}}}}`},
		{name: "unknown probability label", response: unknownProbability},
		{name: "null probability", response: strings.Replace(decisionClassifierResponse("c00"), `"c06":0.14285714285714285`, `"c06":null`, 1)},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			statusCode := test.statusCode
			if statusCode == 0 {
				statusCode = http.StatusOK
			}
			server := decisionResponseServer(t, statusCode, test.response)
			defer server.Close()
			classifier := testDecisionClassifier(server)
			_, err := classifier.Classify(context.Background(), "sensitive question text")
			if err == nil {
				t.Fatal("Classify() accepted invalid response")
			}
			if strings.Contains(err.Error(), "sensitive question text") || strings.Contains(err.Error(), test.response) {
				t.Fatalf("error exposed request or response content: %v", err)
			}
		})
	}
	if _, err := (&DecisionClassifier{}).Classify(context.Background(), "question"); err == nil {
		t.Fatal("Classify() accepted missing API credentials")
	}
	if _, err := testDecisionClassifier(nil).Classify(context.Background(), "  "); err == nil {
		t.Fatal("Classify() accepted an empty question")
	}
}

func TestDecisionClassifierUsesChildTimeout(t *testing.T) {
	releaseHandler := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		<-releaseHandler
	}))
	defer server.Close()
	classifier := testDecisionClassifier(server)
	classifier.timeout = 20 * time.Millisecond
	ctx := context.Background()
	_, err := classifier.Classify(ctx, "question")
	close(releaseHandler)
	if err == nil || !strings.Contains(err.Error(), "deadline exceeded") {
		t.Fatalf("Classify() timeout error = %v", err)
	}
	if ctx.Err() != nil {
		t.Fatalf("child timeout canceled caller context: %v", ctx.Err())
	}
}

func testDecisionClassifier(server *httptest.Server) *DecisionClassifier {
	classifier := &DecisionClassifier{apiKey: "test-key", modelName: "gemini-decision-1", timeout: time.Second}
	if server != nil {
		classifier.baseURL = server.URL
		classifier.client = server.Client()
	}
	return classifier
}

func decisionClassifierResponse(choice string) string {
	probabilities := make(map[string]*float64, len(decisionCategories))
	for _, option := range decisionCategories {
		probability := 1 / float64(len(decisionCategories))
		probabilities[option.label] = &probability
	}
	response := decisionResponse{Answers: map[string]decisionAnswer{
		classificationQuestionID: {Type: "choice", Choice: choice, Probabilities: probabilities},
	}}
	encoded, _ := json.Marshal(response)
	return string(encoded)
}

var _ advisor.Classifier = (*DecisionClassifier)(nil)
