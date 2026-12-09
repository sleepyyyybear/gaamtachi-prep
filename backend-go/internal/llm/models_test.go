package llm_test

import (
	"context"
	"strings"
	"testing"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/llm"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestModelsUseOpenAICompatibleChatAndEmbeddingContracts(t *testing.T) {
	stub := testkit.NewOpenAIStub(t, []float32{0.1, 0.2, 0.3},
		`{"standalone":"persistent headache","queries":[],"keywords":"headache migraine","kind":"OTHER"}`,
		`{"analysis":[{"question":"What is asked?","solution":"They ask about headache care."}],"answer":"Seek care for a persistent headache.","used":[1]}`,
	)
	_, _, queryService, rewriteService, embedService, _, err := llm.BuildModels(context.Background(), modelConfig(stub, 3))
	if err != nil {
		t.Fatalf("build model services: %v", err)
	}

	query, err := embedService.EmbedQuery(context.Background(), "headache question")
	if err != nil {
		t.Fatalf("embed query: %v", err)
	}
	if len(query) != 3 || query[0] != 0.1 || query[2] != 0.3 {
		t.Fatalf("query embedding = %v, want configured vector", query)
	}
	passages, err := embedService.EmbedPassages(context.Background(), []string{"first passage", "second passage"})
	if err != nil {
		t.Fatalf("embed passages: %v", err)
	}
	if len(passages) != 2 || len(passages[1]) != 3 {
		t.Fatalf("passage embeddings = %v, want two three-dimensional vectors", passages)
	}

	rewrite, err := rewriteService.Rewrite(context.Background(), "headache", "en")
	if err != nil {
		t.Fatalf("rewrite question: %v", err)
	}
	if rewrite.Standalone != "persistent headache" || rewrite.Kind != "OTHER" || len(rewrite.Queries) != 0 {
		t.Fatalf("rewrite result = %+v", rewrite)
	}
	generation, err := queryService.Generate(context.Background(), advisor.GenInput{Question: "headache", Language: "en"})
	if err != nil {
		t.Fatalf("generate answer: %v", err)
	}
	if len(generation.Analysis) != 1 || generation.Analysis[0].Question != "What is asked?" || generation.Analysis[0].Solution != "They ask about headache care." || generation.Answer != "Seek care for a persistent headache." || len(generation.Used) != 1 || generation.Used[0] != 1 {
		t.Fatalf("generation result = %+v", generation)
	}

	embeddingRequests := stub.EmbeddingRequests()
	if len(embeddingRequests) != 2 {
		t.Fatalf("embedding request count = %d, want 2", len(embeddingRequests))
	}
	if embeddingRequests[0]["model"] != "mock-embed" || embeddingRequests[0]["dimensions"] != float64(3) {
		t.Fatalf("embedding request contract = %+v", embeddingRequests[0])
	}
	chatRequests := stub.ChatRequests()
	if len(chatRequests) != 2 {
		t.Fatalf("chat request count = %d, want rewrite and answer only", len(chatRequests))
	}
	for _, request := range chatRequests {
		if request["model"] != "mock-chat" {
			t.Fatalf("chat model = %v, want mock-chat", request["model"])
		}
		if _, ok := request["messages"].([]any); !ok {
			t.Fatalf("chat request has no messages array: %+v", request)
		}
	}
}

func TestModelsRejectUnexpectedEmbeddingDimensions(t *testing.T) {
	stub := testkit.NewOpenAIStub(t, []float32{0.1, 0.2})
	_, _, _, _, embedService, _, err := llm.BuildModels(context.Background(), modelConfig(stub, 3))
	if err != nil {
		t.Fatalf("build model services: %v", err)
	}
	if _, err := embedService.EmbedQuery(context.Background(), "query"); err == nil || !strings.Contains(err.Error(), "embedding has 2 dimensions") {
		t.Fatalf("wrong-dimension embedding error = %v", err)
	}
}

func modelConfig(stub *testkit.OpenAIStub, dimensions int) *config.Config {
	return &config.Config{
		ChatBaseURL: stub.BaseURL(), ChatAPIKey: "dummy-chat-key", ChatModel: "mock-chat",
		EmbedBaseURL: stub.BaseURL(), EmbedAPIKey: "dummy-embed-key", EmbedModel: "mock-embed",
		EmbedDim: dimensions, EmbedSendDimensions: true, EmbedInputTypeMode: "field",
	}
}
