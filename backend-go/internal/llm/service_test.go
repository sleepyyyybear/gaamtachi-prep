package llm

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"testing"

	"github.com/gaamtachi/advisor/internal/advisor"
	"github.com/gaamtachi/advisor/internal/config"
	"github.com/gaamtachi/advisor/internal/testkit"
)

func TestNamedServicesRouteModelsAndGenerationSettings(t *testing.T) {
	ctx := context.Background()
	gemini := testkit.NewGeminiStub(t, []float32{0.1, 0.2, 0.3},
		`{"standalone":"persistent headache","queries":["What HIV testing guidance is available?","Tài liệu nào nói về xét nghiệm HIV?"],"keywords":"headache care | đau đầu","kind":"TESTING"}`)
	compatible := testkit.NewOpenAIStub(t, nil,
		`{"analysis":[{"question":"What is asked?","solution":"A PrEP question."}],"answer":"Follow the clinical guidance.","used":[1]}`)
	_, _, queryService, rewriteService, embedService, _, err := BuildModels(ctx, &config.Config{
		ChatBaseURL: compatible.BaseURL(), ChatAPIKey: "compat-key", ChatModel: "old-chat",
		RewriteProvider: "googleai", RewriteModel: "googleai/gemini-flash-latest",
		RewriteTemperature: 0.1, RewriteMaxTokens: 140,
		GenerateProvider: "openai", GenerateModel: "budget-answer-model",
		GenerateTemperature: 0.4, GenerateMaxTokens: 520,
		GeminiAPIKey: "gemini-test-key", GeminiBaseURL: gemini.BaseURL(),
		EmbedProvider: "googleai", EmbedModel: "googleai/gemini-embedding-001", EmbedDim: 3,
		EmbedSendDimensions: true, EmbedQueryTaskType: "RETRIEVAL_QUERY", EmbedPassageTaskType: "RETRIEVAL_DOCUMENT",
	})
	if err != nil {
		t.Fatalf("BuildModels(): %v", err)
	}
	query, err := embedService.EmbedQuery(ctx, "headache question")
	if err != nil {
		t.Fatalf("EmbedQuery(): %v", err)
	}
	passages, err := embedService.EmbedPassages(ctx, []string{"first passage", "second passage"})
	if err != nil {
		t.Fatalf("EmbedPassages(): %v", err)
	}
	if len(query) != 3 || len(passages) != 2 || len(passages[1]) != 3 {
		t.Fatalf("embedding outputs: query=%v passages=%v", query, passages)
	}
	rewrite, err := rewriteService.Rewrite(ctx, "headache", "en")
	if err != nil {
		t.Fatalf("Rewrite(): %v", err)
	}
	if rewrite.Standalone != "persistent headache" {
		t.Fatalf("rewrite = %+v", rewrite)
	}
	if len(rewrite.Queries) != 2 || rewrite.Kind != "TESTING" {
		t.Fatalf("rewrite fields were not decoded: %+v", rewrite)
	}
	answer, err := queryService.Generate(ctx, advisor.GenInput{Question: "headache", Language: "en"})
	if err != nil {
		t.Fatalf("Generate(): %v", err)
	}
	if len(answer.Analysis) != 1 || answer.Analysis[0].Question != "What is asked?" || answer.Analysis[0].Solution != "A PrEP question." || answer.Answer != "Follow the clinical guidance." || len(answer.Used) != 1 || answer.Used[0] != 1 {
		t.Fatalf("generation = %+v", answer)
	}

	geminiRequests := gemini.Requests()
	var geminiGeneration map[string]any
	var geminiGenerationPath string
	var queryTaskType, passageTaskType string
	for _, request := range geminiRequests {
		switch {
		case strings.Contains(request.Path, ":generateContent"):
			geminiGeneration = request.Body
			geminiGenerationPath = request.Path
		case strings.Contains(request.Path, ":batchEmbedContents") || strings.Contains(request.Path, ":embedContent"):
			embedRequests, ok := request.Body["requests"].([]any)
			if !ok {
				t.Errorf("Gemini embedding request has no batch: %+v", request.Body)
				continue
			}
			for _, raw := range embedRequests {
				embedRequest, ok := raw.(map[string]any)
				if !ok {
					t.Errorf("invalid embedding request item %T", raw)
					continue
				}
				switch embedRequest["taskType"] {
				case "RETRIEVAL_QUERY":
					queryTaskType = "RETRIEVAL_QUERY"
				case "RETRIEVAL_DOCUMENT":
					passageTaskType = "RETRIEVAL_DOCUMENT"
				}
				if embedRequest["outputDimensionality"] != float64(3) {
					t.Errorf("Gemini embedding dimensions = %v, want 3", embedRequest["outputDimensionality"])
				}
				if !strings.Contains(embedRequest["model"].(string), "models/gemini-embedding-001") {
					t.Errorf("embedding model = %v", embedRequest["model"])
				}
			}
		}
	}
	if geminiGeneration == nil || !strings.Contains(geminiGenerationPath, "gemini-flash-latest") {
		t.Fatalf("Gemini generation request = %+v", geminiGeneration)
	}
	generationConfig, ok := geminiGeneration["generationConfig"].(map[string]any)
	if !ok || generationConfig["maxOutputTokens"] != float64(140) {
		t.Fatalf("Gemini generation config = %+v", geminiGeneration["generationConfig"])
	}
	thinkingConfig, ok := generationConfig["thinkingConfig"].(map[string]any)
	if !ok || thinkingConfig["thinkingLevel"] != "MEDIUM" {
		t.Fatalf("Gemini generation thinking config = %+v", generationConfig["thinkingConfig"])
	}
	if queryTaskType != "RETRIEVAL_QUERY" || passageTaskType != "RETRIEVAL_DOCUMENT" {
		t.Fatalf("Gemini embedding task types = query:%q passage:%q; requests=%+v", queryTaskType, passageTaskType, geminiRequests)
	}
	if len(geminiRequests) != 3 {
		t.Fatalf("Gemini requests = %+v, want query, passage and rewrite only", geminiRequests)
	}
	compatibleRequests := compatible.ChatRequests()
	if len(compatibleRequests) != 1 {
		t.Fatalf("compatible chat requests = %+v", compatibleRequests)
	}
	if compatibleRequests[0]["model"] != "budget-answer-model" || compatibleRequests[0]["temperature"] != 0.4 || compatibleRequests[0]["max_tokens"] != float64(520) {
		t.Fatalf("compatible generation request = %+v", compatibleRequests[0])
	}
}

func TestGeminiEmbeddingRejectsUnexpectedDimensions(t *testing.T) {
	stub := testkit.NewGeminiStub(t, []float32{0.1, 0.2})
	_, _, _, _, embedService, _, err := BuildModels(context.Background(), &config.Config{
		RewriteProvider: "googleai", RewriteModel: "gemini-flash-latest",
		GenerateProvider: "googleai", GenerateModel: "gemini-flash-latest",
		GeminiAPIKey: "test-key", GeminiBaseURL: stub.BaseURL(),
		EmbedProvider: "googleai", EmbedModel: "gemini-embedding-001", EmbedDim: 3,
	})
	if err != nil {
		t.Fatalf("BuildModels(): %v", err)
	}
	if _, err := embedService.EmbedQuery(context.Background(), "query"); err == nil || !strings.Contains(err.Error(), "embedding has 2 dimensions") {
		t.Fatalf("wrong-dimension embedding error = %v", err)
	}
}

func TestOperationServicesDelegateNamedCallsAndTypedResults(t *testing.T) {
	ctx := context.Background()
	model := &recordingModel{}
	rewriteTool := testToolRef("rewrite-tool")
	rewriteService := (&RewriteService{model: model}).WithTools(rewriteTool)
	rewrite, err := rewriteService.Rewrite(ctx, "question <with tags>", "en")
	if err != nil {
		t.Fatalf("Rewrite(): %v", err)
	}
	if rewrite.Standalone != "standalone" || len(rewrite.Queries) != 2 || rewrite.Kind != "HOW_TO" {
		t.Fatalf("rewrite result = %+v", rewrite)
	}
	input := advisor.GenInput{Question: "question", Language: "en"}
	queryService := &QueryService{model: model}
	answer, err := queryService.Generate(ctx, input)
	if err != nil {
		t.Fatalf("QueryService.Generate(): %v", err)
	}
	if len(answer.Analysis) != 1 || answer.Analysis[0].Question != "What is asked?" || answer.Analysis[0].Solution != "A PrEP question." || answer.Answer != "answer" || len(answer.Used) != 1 || answer.Used[0] != 1 || len(model.generateRequests) != 2 {
		t.Fatalf("answer=%+v generate requests=%+v", answer, model.generateRequests)
	}
	rewriteRequest, queryRequest := model.generateRequests[0], model.generateRequests[1]
	if rewriteRequest.Profile != rewriteProfileName || rewriteRequest.System != advisor.RewritePrompt || rewriteRequest.Prompt != "<language>en</language>\n<question>\nquestion ‹with tags›\n</question>" {
		t.Fatalf("rewrite request = %+v", rewriteRequest)
	}
	if len(rewriteRequest.Tools) != 1 || rewriteRequest.Tools[0].Name() != "rewrite-tool" {
		t.Fatalf("rewrite tools = %+v", rewriteRequest.Tools)
	}
	if queryRequest.Profile != queryProfileName || queryRequest.System != advisor.SystemPrompt || queryRequest.Prompt != advisor.UserPrompt(input) || len(queryRequest.Tools) != 0 {
		t.Fatalf("query request = %+v", queryRequest)
	}

	embedService := &EmbedService{model: model, dim: 3}
	queryVector, err := embedService.EmbedQuery(ctx, "query text")
	if err != nil {
		t.Fatalf("EmbedQuery(): %v", err)
	}
	passageVectors, err := embedService.EmbedPassages(ctx, []string{"first passage", "second passage"})
	if err != nil {
		t.Fatalf("EmbedPassages(): %v", err)
	}
	if len(queryVector) != 3 || len(passageVectors) != 2 || len(passageVectors[1]) != 3 {
		t.Fatalf("embedding outputs: query=%v passages=%v", queryVector, passageVectors)
	}
	if len(model.embedRequests) != 2 || model.embedRequests[0].Profile != embeddingProfileName || model.embedRequests[0].Role != queryEmbeddingRole || len(model.embedRequests[0].Texts) != 1 || model.embedRequests[0].Texts[0] != "query text" {
		t.Fatalf("query embedding request = %+v", model.embedRequests)
	}
	if model.embedRequests[1].Profile != embeddingProfileName || model.embedRequests[1].Role != passageEmbeddingRole || len(model.embedRequests[1].Texts) != 2 {
		t.Fatalf("passage embedding request = %+v", model.embedRequests[1])
	}
}

func TestAdviceParsesAnalysisAnswerAndUsed(t *testing.T) {
	response := []byte(`{"analysis":[{"question":"What is asked?","solution":"A PrEP question."}],"answer":"answer","used":[1]}`)
	var output advisor.Advice
	if err := json.Unmarshal(response, &output); err != nil {
		t.Fatalf("unmarshal Advice: %v", err)
	}
	if len(output.Analysis) != 1 || output.Analysis[0].Question != "What is asked?" || output.Analysis[0].Solution != "A PrEP question." || output.Answer != "answer" || len(output.Used) != 1 || output.Used[0] != 1 {
		t.Fatalf("Advice = %+v", output)
	}
	encoded, err := json.Marshal(output)
	if err != nil {
		t.Fatalf("marshal Advice: %v", err)
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(encoded, &fields); err != nil {
		t.Fatalf("unmarshal Advice JSON: %v", err)
	}
	if len(fields) != 3 || fields["analysis"] == nil || fields["answer"] == nil || fields["used"] == nil {
		t.Fatalf("Advice JSON fields = %s", encoded)
	}
}

func TestOperationServicesRejectMissingStructuredOutput(t *testing.T) {
	model := &recordingModel{empty: true}
	if _, err := (&RewriteService{model: model}).Rewrite(context.Background(), "question", "en"); err == nil || err.Error() != "empty rewrite" {
		t.Fatalf("empty rewrite error = %v", err)
	}
	if _, err := (&QueryService{model: model}).Generate(context.Background(), advisor.GenInput{}); err == nil || err.Error() != "empty generation" {
		t.Fatalf("empty generation error = %v", err)
	}
}

func TestRewritePromptUsesRequestLanguageContext(t *testing.T) {
	model := &recordingModel{}
	if _, err := (&RewriteService{model: model}).Rewrite(context.Background(), "câu hỏi", "vi"); err != nil {
		t.Fatalf("Rewrite(): %v", err)
	}
	if len(model.generateRequests) != 1 || !strings.HasPrefix(model.generateRequests[0].Prompt, "<language>vi</language>\n") {
		t.Fatalf("rewrite prompt did not include Vietnamese context: %+v", model.generateRequests)
	}
}

type recordingModel struct {
	generateRequests []GenerateRequest
	embedRequests    []EmbedRequest
	empty            bool
}

func (m *recordingModel) Generate(_ context.Context, request GenerateRequest) (GenerateResult, error) {
	m.generateRequests = append(m.generateRequests, request)
	switch output := request.Output.(type) {
	case *advisor.Rewrite:
		*output = advisor.Rewrite{
			Standalone: "standalone",
			Queries:    []string{"What is the question?", "Tài liệu nào giải thích câu hỏi?"},
			Keywords:   "question | câu hỏi",
			Kind:       "HOW_TO",
		}
	case *advisor.Advice:
		*output = advisor.Advice{
			Analysis: []advisor.Step{{Question: "What is asked?", Solution: "A PrEP question."}},
			Answer:   "answer",
			Used:     []int{1},
		}
	default:
		return GenerateResult{}, fmt.Errorf("unexpected generation output type %T", request.Output)
	}
	return GenerateResult{HasOutput: !m.empty}, nil
}

func (m *recordingModel) Embed(_ context.Context, request EmbedRequest) (EmbedResult, error) {
	m.embedRequests = append(m.embedRequests, request)
	vectors := make([][]float32, len(request.Texts))
	for i := range vectors {
		vectors[i] = []float32{0.1, 0.2, 0.3}
	}
	return EmbedResult{Vectors: vectors}, nil
}

type testToolRef string

func (r testToolRef) Name() string { return string(r) }
