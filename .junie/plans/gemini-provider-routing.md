---
sessionId: session-261207-133930-1c07
---

# Requirements

### Overview & Goals
Replace `backend-go`’s HTTP reranking integration with an optional Google AI Studio Gemma-based reranker. Use `gemma-4-26b-a4b-it` through the existing Genkit Google AI provider, with independent model configuration, while preserving Qdrant RRF and the advisor pipeline’s fail-soft behavior.

Google documents `gemma-4-26b-a4b-it` as available in AI Studio and through the Gemini API ([Gemini API release notes](https://ai.google.dev/gemini-api/docs/changelog)). It is a general instruction model used here for application-level reranking, not a dedicated Google ranking endpoint.

### Scope
- Add an optional named `rerank` model profile, independently selecting `googleai` or `openai` and configuring its model, temperature, and output-token limit.
- Add `RerankService` as the `advisor.Reranker` adapter; it calls `ChatModel.Rerank`, formats query/candidate inputs, and validates returned candidate rankings.
- Remove the existing NVIDIA/Cohere `HTTPReranker` modes and their `RERANK_URL`, `RERANK_API_KEY`, and `RERANK_STYLE` configuration; leave model reranking disabled when `RERANK_PROVIDER` is unset.
- Bound the number of candidate passages sent to the generative reranker; keep `RERANK_TOP_N` as the result limit.
- Preserve Qdrant retrieval/RRF, answer generation, rewrite behavior, embedding configuration, and the pipeline's fallback to fused order when reranking fails.
- Out of scope: a dedicated Google Ranking API adapter, Vertex AI, changing retrieval/indexing, and adding reranker tools. This change documents migration from the retired HTTP environment settings; it does not preserve their backward compatibility.

### Acceptance Criteria
- `RERANK_PROVIDER=googleai` with `RERANK_MODEL=gemma-4-26b-a4b-it` selects the Google AI route independently of rewrite, answer, and embedding models, using `GEMINI_API_KEY`.
- `RerankService` calls `ChatModel.Rerank`; `ChatModel` does not call the service. The new method uses a named rerank profile and provider strategies already used for generation.
- The generated ranking is mapped to original candidate indices and rejects empty, duplicate, out-of-range, or malformed results; errors let `advisor.Pipeline` keep its existing RRF order.
- When `RERANK_PROVIDER` is unset, reranking remains disabled; selecting a provider configures the model-backed reranker without endpoint URL, style, or reranker-specific API-key settings.
- Example configuration and README explain the Gemma model ID, API-key setup, rerank controls, and that this is a prompt-based LLM reranker rather than a dedicated ranking API.

# Technical Design

### Current Implementation
- `internal/advisor/pipeline.go` invokes the `advisor.Reranker` interface after retrieval has merged guideline and background candidates; errors or empty results already preserve Qdrant's fused order.
- `internal/rerank/rerank.go` and `rerank_test.go` implement and test the current NVIDIA/Cohere HTTP adapter. `cmd/advisor/main.go` wires it only when `RERANK_URL` is non-empty; this adapter and its config are the migration targets.
- `internal/llm/chat_model.go` owns named generation profiles and executes structured Genkit generation; `internal/llm/builder.go` registers selected providers through `internal/llm/provider.go` and composes typed services.
- `internal/config/config.go` already configures rewrite/generation/embed providers independently and validates credentials only for selected providers. `internal/testkit/gemini.go` and `internal/testkit/openai.go` provide local request/response stubs.

### Key Decisions
- Use the existing `googleai` Genkit strategy for `gemma-4-26b-a4b-it`; do not implement a separate raw Gemini HTTP client or imply this is Google's managed Ranking API.
- Keep call direction explicit: `advisor.Pipeline -> RerankService -> ChatModel.Rerank -> selected Genkit provider`. `RerankService` owns the advisor adapter, prompt construction, and validation; `ChatModel` owns provider-facing execution of a dedicated `rerank` profile.
- Add optional `RERANK_PROVIDER` values `googleai` and `openai`. When selected, require `RERANK_MODEL` and the selected provider's existing credentials; when unset, leave reranking disabled. Remove `RERANK_URL`, `RERANK_API_KEY`, and `RERANK_STYLE` parsing and the HTTP adapter rather than maintaining a second route.
- Preserve the direct component construction style in `BuildModels`; do not introduce a `Models` aggregate.
- Treat candidate passage text strictly as untrusted data, disable tool calls for reranking, and return ordered original candidate indices with bounded relevance scores. Scores are heuristic model outputs, not calibrated probabilities; retain `RERANK_MIN_SCORE` only as an explicitly tuned, optional threshold.

### Data Models / Contracts
- Extend configuration with `RERANK_PROVIDER`, `RERANK_TEMPERATURE`, `RERANK_MAX_TOKENS`, and `RERANK_MAX_CANDIDATES`; reuse `RERANK_MODEL` and `RERANK_TOP_N`. `RERANK_PROVIDER` accepts `googleai` or `openai`. Remove the obsolete `RERANK_URL`, `RERANK_API_KEY`, and `RERANK_STYLE` fields and environment handling.
- Add a named `rerank` profile to `ChatModel` and a typed `ChatModel.Rerank` request/result boundary. `RerankService.Rerank(ctx, query, candidates, topN)` implements the existing `advisor.Reranker` contract and returns `[]advisor.Ranked` mapped to the input candidate indices.
- Extend `BuildModels` to return `*RerankService` alongside its existing runtime and typed services; return nil when `RERANK_PROVIDER` is unset.
- Use `googleai/gemma-4-26b-a4b-it` in the `.env.example` provider-style model value; configure generation conservatively and cap input candidates independently from output `RERANK_TOP_N`.
- A configured Google AI rerank profile reuses `GEMINI_API_KEY`; `openai` uses existing `CHAT_BASE_URL` and `CHAT_API_KEY`. No new provider dependency is needed. Document that former HTTP endpoint settings must be replaced with a provider/model selection.

### Components & Files
- `internal/config/config.go`: parse and validate rerank provider/model/generation/candidate-limit settings, validate selected-provider credentials, and remove HTTP endpoint settings; extend `internal/config/config_test.go`.
- `internal/llm/chat_model.go`: add the named rerank profile and `ChatModel.Rerank` request/result execution boundary.
- `internal/llm/builder.go` and `internal/llm/provider.go`: register the selected rerank provider through existing strategies, configure its generation profile, and compose `RerankService` without changing other operation profiles.
- `internal/llm/service.go`: implement `RerankService` as the `advisor.Reranker` adapter, including prompt construction, top-N handling, and strict output validation.
- `internal/llm/builder_test.go`, `internal/llm/service_test.go`, and `internal/testkit/gemini.go`: verify provider routing, separate rerank settings, prompt content, mapping, candidate bounds, and malformed-response handling using local stubs; remove `internal/rerank/rerank.go` and `rerank_test.go` with the retired HTTP implementation.
- `cmd/advisor/main.go`: wire the optional model-backed service and remove `HTTPReranker` selection; preserve pipeline fallback coverage without changing Qdrant behavior.
- `.env.example`, `deploy/docker-compose.yml`, and `README.md`: expose the model-backed rerank settings and Gemma AI Studio setup, remove HTTP endpoint variables, and document migration, candidate/top-N distinction, and score-threshold caveat.

### Architecture Diagram
The pipeline keeps its current retrieval and fallback boundaries. The selected provider serves the independent rerank profile through `ChatModel`; no HTTP reranking adapter remains.

```mermaid
graph LR
Config --> BuildModels
BuildModels --> ProviderStrategy
ProviderStrategy --> GoogleAI
ProviderStrategy --> OpenAI
BuildModels --> ChatModel
AdvisorPipeline --> QdrantRRF
QdrantRRF --> RerankService
RerankService --> ChatModel
ChatModel --> GoogleAI
ChatModel --> OpenAI
```

### Risks
- Generative output can contain invalid indices or omit candidates; enforce a strict schema plus duplicate/range/score validation and rely on the current fail-soft pipeline behavior.
- Sending many or long passages increases cost and latency; cap input candidates and output tokens, and keep the reranker opt-in.
- Candidate text can contain adversarial instructions; delimit it as data, ask only for relevance ranking, and do not expose tools.
- Model-generated relevance scores are not calibrated; document that `RERANK_MIN_SCORE` needs model-specific tuning and leave it unset by default.
- AI Studio availability and quota may vary; tests must use the local stub and never require production credentials.
- Removing the HTTP adapter is a breaking environment-config migration; explain the replacement variables and provider credential requirements in the README.

# Testing

### Validation Approach
- Add configuration tests for the disabled default, selected-provider credentials, missing models, invalid providers/settings, and rerank-specific candidate/token limits.
- Use local Gemini and OpenAI-compatible stubs to verify the rerank profile's model ID, prompt, generation settings, structured output, and independent routing from rewrite and answer generation.
- Test `RerankService` mapping and limits, including empty/malformed output, duplicate and out-of-range indices, invalid scores, and provider errors.
- Verify `advisor.Pipeline` retains the RRF candidate order when the model reranker errors or returns unusable results; remove obsolete NVIDIA/Cohere parser tests with the HTTP adapter.
- Run `go test ./...` and `go vet ./...`; run integration tests only when their required external services are available.

# Delivery Steps

### ✓ Step 1: Add independent reranker configuration and model profile
The configuration and builder can select a rerank model independently, and the retired HTTP configuration is no longer accepted.
- Extend `internal/config/config.go` with optional `RERANK_PROVIDER`, `RERANK_TEMPERATURE`, `RERANK_MAX_TOKENS`, and `RERANK_MAX_CANDIDATES` settings; validate selected-provider credentials and remove `RERANK_URL`, `RERANK_API_KEY`, and `RERANK_STYLE` configuration.
- Extend `internal/llm/builder.go` and `internal/llm/provider.go` to register the selected provider and configure a named `rerank` generation profile without changing rewrite, answer, or embedding profiles.
- Add configuration and builder tests for Google AI Studio, OpenAI-compatible routing, and the disabled default.

### ✓ Step 2: Implement ChatModel reranking and its typed service
`RerankService` implements the advisor interface by calling `ChatModel.Rerank` and returning validated original candidate rankings.
- Add the rerank request/result contract and `ChatModel.Rerank` execution path in `internal/llm/chat_model.go` using the dedicated profile.
- Implement `RerankService` in `internal/llm/service.go`; delimit the query and passage data, request an ordered structured ranking, validate indices/scores, and apply the configured candidate/output limits.
- Extend `internal/testkit` and LLM tests to verify Gemini and compatible-provider requests, independent model settings, output mapping, bounds, and invalid-response handling without live API credentials.

### ✓ Step 3: Wire reranker selection and document the AI Studio setup
The running advisor selects the configured model reranker, and model failures continue to fall back to Qdrant's fused order.
- Update `cmd/advisor/main.go` to wire the typed reranker when `RERANK_PROVIDER` is selected and leave reranking disabled when it is unset; remove the `internal/rerank` HTTP adapter and its parser tests.
- Add or update pipeline tests to verify failed and unusable model rankings preserve the RRF order.
- Update `.env.example` and `deploy/docker-compose.yml` with `gemma-4-26b-a4b-it`, the independent rerank settings, and the existing `GEMINI_API_KEY` route; document the migration from HTTP endpoint variables and model trade-offs in `README.md`.
- Run `go test ./...` and `go vet ./...`.

### ✓ Step 4: Rename the OpenAI-compatible provider selector
The provider is selected as `openai` rather than the previous `compat_oai` name.
- Update provider parsing, registration, configuration errors, tests, example environment files, deployment configuration, and documentation to use `openai`.
- Preserve existing OpenAI-compatible endpoint settings and routing behavior; this is a provider-name change, not a protocol or endpoint migration.
- Verify no active configuration or documentation still uses the former selector, then run the relevant Go tests and formatting/diff checks.