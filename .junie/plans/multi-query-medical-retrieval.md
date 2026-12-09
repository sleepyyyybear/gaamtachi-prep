---
sessionId: session-261209-094019-pb09
---

# Requirements

### Overview & Goals
Make RAG-Fusion the only normal retrieval flow for in-scope Advisor questions. Remove the operator-selectable single-query mode while preserving safe fallbacks and the separately optional post-fusion reranker.

### Scope
- Always attempt the existing rewrite step for in-scope questions, search the original question together with its validated query variants, and fuse every successful result list using the existing weighted reciprocal-rank fusion (RRF).
- Remove `MULTI_QUERY_ENABLED` and `REWRITE_ENABLED` as ways to bypass rewriting or fusion; wire the rewrite service unconditionally in the serving and evaluation pipelines.
- Keep existing emergency/off-topic handling, query validation, bounded concurrency, partial-result behavior, Qdrant dense+sparse hybrid search, and optional post-fusion reranking.
- Preserve the original-question retrieval fallback for a failed or invalid rewrite, but treat it only as runtime resilience—not a configurable retrieval mode.
- Update the retrieval evaluator and documentation so they evaluate and describe RAG-Fusion as mandatory; retain optional reranker comparisons.
- No Flutter/UI or loading-progress changes are in scope.

### Acceptance Criteria
- Every in-scope request attempts query rewriting and routes available query result lists through weighted RRF; there is no supported configuration or evaluation switch for the ordinary single-query path.
- Valid rewritten variants remain bounded and bilingual; the original question remains an independent anchor, and partial search success still contributes to the fused candidate pool.
- Rewrite failure, invalid output, emergency requests, off-topic requests, and total retrieval failure retain their existing safe behavior without introducing a normal single-query mode.
- The optional reranker remains downstream of RAG-Fusion and does not determine whether fusion runs.
- Configuration, deployment examples, integration tests, evaluator output/CLI, and README instructions no longer claim that RAG-Fusion is optional.

# Technical Design

### Current Implementation
- `backend-go/internal/advisor/pipeline.go` already supports bounded concurrent query searches and weighted RRF (`original` weight 2, generated-query weight 1, RRF constant 60), but gates that route on `Pipeline.MultiQueryEnabled`; otherwise it uses the single-query path. Query-level Qdrant searches already perform dense+sparse hybrid retrieval, and the optional reranker runs after the outer fusion/selection path.
- `backend-go/internal/advisor/prompts/rewrite.md` asks for 2–4 complementary English/Vietnamese queries for in-scope requests. `rewrite_validation.go` validates query count, language coverage, duplicates, length, and unsafe content; its fallback retains the original question. Urgent requests and `kind == OTHER` have distinct existing handling.
- `backend-go/internal/config/config.go` exposes both `RewriteEnabled` and `MultiQueryEnabled`; `cmd/advisor/main.go` copies the latter into the pipeline and only wires `rewriteService` when rewriting is enabled. `cmd/advisor/stack_integration_test.go` mirrors that conditional wiring.
- `docker-compose.yml` exports `MULTI_QUERY_ENABLED`; `backend-go/README.md` documents the flag as default-off and lists multi-query on/off benchmark commands.
- `backend-go/cmd/retrieval-eval/main.go` exposes `-multi-query=off|on` and an optional report flag, but its constructed pipeline currently does not copy the setting into `Pipeline.MultiQueryEnabled`; it conditionally wires rewriting instead.

### Key Decisions
- **One normal retrieval strategy:** always invoke the rewrite-capable RAG-Fusion path for in-scope questions and always fuse the successful ranked lists. Remove both opt-out switches rather than changing defaults alone, so deployment configuration cannot silently restore single-query behavior.
- **Resilience is not an alternate mode:** if rewrite output is unavailable or invalid, retain the existing original-question fallback and pass its result through the same candidate selection flow. Preserve emergency/off-topic short-circuits and partial-query success.
- **Keep reranking independent:** `Reranker` remains optional and may reorder the fused pool; it must never enable, disable, or replace RAG-Fusion.
- **Do not retune retrieval in this change:** retain the current weights, query bounds, Qdrant dense+sparse search, filters, selection, and answer/citation contracts. Use the existing synthetic bilingual evaluation to validate the mandatory route.

### Proposed Changes
- In `advisor.Pipeline`, remove `MultiQueryEnabled` and its single-query branch. Always build the query set from the original question and validated rewrite variants and use the existing bounded search and weighted-RRF implementation; keep the existing safe fallback if rewrite is nil, fails, or yields no valid variants.
- Remove `RewriteEnabled` and `MultiQueryEnabled` from `config.Config` and their environment parsing. In `cmd/advisor/main.go` and `cmd/advisor/stack_integration_test.go`, always inject the rewrite service into the pipeline.
- Remove `MULTI_QUERY_ENABLED` from `docker-compose.yml` and retire the README's multi-query opt-out guidance. Update the evaluation CLI/report to identify the RAG-Fusion route unconditionally, remove its off/on mode, wire rewriting unconditionally, and keep `-reranker=off|on` as a separate optional comparison.
- Update pipeline, configuration, integration, and evaluation tests to assert the mandatory route and preserve rewrite-failure, partial-search, urgent, off-topic, and reranker behavior.

### Architecture Diagram
For in-scope questions, query rewrite and cross-query fusion form the standard path. A rewrite failure falls back to the original anchor within the same retrieval flow; emergency/off-topic decisions retain their existing short-circuits.

```mermaid
graph LR
U[Advisor question] --> W[Rewrite and validate]
W --> Q[Original plus variants]
W -->|failure or invalid| O[Original anchor fallback]
Q --> S[Bounded Qdrant hybrid searches]
O --> S
S --> F[Weighted RRF fusion]
F --> R[Optional reranker]
R --> G[Selection and guarded answer]
U -->|urgent or off-topic| X[Existing safe handling]
```

### Risks
- Mandatory rewrite increases model calls and end-to-end latency compared with the former default-off mode; preserve the existing query cap, concurrency bound, per-query timeout, and overall Advisor deadline.
- Removing environment switches changes operator expectations; update Compose and README examples together, and ensure the evaluator cannot accidentally benchmark a disabled route.
- The synthetic evaluation runner requires configured model/Qdrant services for live retrieval measurements; do not treat unavailable external credentials as proof of retrieval quality.

# Testing

### Validation Approach
- Update and run focused `backend-go/internal/advisor`, `internal/config`, and `cmd/advisor` tests, then run `cd backend-go && go test ./...`.
- Exercise the retrieval evaluator on the existing synthetic bilingual dataset when model and Qdrant configuration is available; confirm its only retrieval mode is RAG-Fusion and reranker on/off remains independent.
- Search backend configuration, Compose, tests, and README for stale `MULTI_QUERY_ENABLED`, `REWRITE_ENABLED`, and `-multi-query` references.

### Key Scenarios
- A valid rewrite launches searches for the original anchor and validated variants, and candidate ordering reflects weighted RRF across successful lists.
- Rewrite failure/invalid output, one or more failed query searches, cancellation, urgent classification, and off-topic output preserve their established fallback/short-circuit behavior.
- Fusion remains active with the reranker absent, and the reranker continues to act only after fusion when configured.
- Serving and integration pipelines always receive the rewrite service; the evaluation command reports RAG-Fusion without an off-mode option.

# Requirements

### Overview & Goals
Replace Advisor's changing, model-generated progress detail with a simple local loading-text animation. Remove progress-only model usage and progress SSE events to reduce cost, while preserving answer-generation and retrieval behavior.

### Scope
- Show a generic Advisor loading label whose punctuation loops locally: base text, `.`, `..`, `...`, `....`, then reset.
- Remove the separate progress-generation LLM call and progress-only generated rewrite steps.
- Remove stage/step progress events from the backend SSE stream and stop parsing or rendering them in Flutter; keep answer/error delivery and request cancellation.
- Preserve the structured `{streak, regimen, language}` context sent with the actual answer request.
- Keep multi-query retrieval, answer generation, Pet Chat loading behavior, and the unified Chat/FAQ experience unchanged.

### Functional Requirements
- The loading animation is driven entirely by Flutter request state and continues without any backend progress callback.
- The animation is shown only while an Advisor request is active and stops on answer, error, cancellation, or widget disposal.
- No retrieval, model-stage, or generated explanation text is exposed in the temporary Advisor bubble.
- Existing answer, error, quota, cancellation, and structured answer-context behavior remains intact.

# Technical Design

### Current Implementation
- `backend-go/internal/advisor/pipeline.go` has an optional `ProgressGenerator`, calls it to generate statuses, and carries generated rewrite `Steps` into retrieval progress callbacks.
- `backend-go/internal/advisor/progress.go` defines fixed stage callbacks and generated-step callbacks; `backend-go/internal/httpapi/server.go` emits stage/step SSE events.
- `backend-go/internal/llm/builder.go`, `backend-go/internal/llm/service.go`, and `backend-go/cmd/advisor/main.go` construct and wire the additional progress model service.
- `flutter/lib/services/advisor_gateway.dart` and `flutter/lib/services/http_advisor_gateway.dart` expose and parse progress callbacks; `flutter/lib/store/app_store.dart` turns them into changing text in the temporary Advisor message.
- `flutter/lib/ui/kit.dart` renders chat messages as static translated strings through `WChat`/`WChatLive`; it is the UI boundary for a local-only animation.

### Key Decisions
- **Remove all backend progress events:** remove both generated progress text and fixed stage/step SSE events; retain the answer/error stream and cancellation transport.
- **Keep retrieval transformations but not progress output:** retain query rewriting and multi-query retrieval, while removing only the progress-specific `Steps` output from the rewrite response and prompt.
- **Preserve answer context:** continue sending `{streak, regimen, language}` to the answer model; only progress-specific model work and generated output are removed.
- **Animate in Flutter:** render a localized generic Advisor label with punctuation cycling locally; do not create or send progress text through `AppStore` callbacks.

### Proposed Changes
- Remove `ProgressGenerator` and its call from the Advisor pipeline, remove its model construction/wiring, and remove rewrite `Steps` validation/prompting and progress reporting.
- Remove stage/step SSE emission while retaining answer/error events, heartbeats, and request cancellation.
- Remove progress callback parameters and event parsing from Flutter gateway contracts; retain abortable request behavior.
- Render the temporary Advisor placeholder in `WChat` as a local looping animation using request-busy state; leave Pet Chat's loading message unchanged and preserve the answer-context map.

### File Structure
- Backend pipeline and SSE: `backend-go/internal/advisor/pipeline.go`, `backend-go/internal/advisor/progress.go`, `backend-go/internal/advisor/prompts/rewrite.md`, `backend-go/internal/advisor/rewrite_validation.go`, `backend-go/internal/httpapi/server.go`.
- Backend model setup: `backend-go/internal/llm/builder.go`, `backend-go/internal/llm/service.go`, `backend-go/cmd/advisor/main.go`.
- Flutter gateway and state: `flutter/lib/services/advisor_gateway.dart`, `flutter/lib/services/http_advisor_gateway.dart`, `flutter/lib/store/app_store.dart`.
- Flutter rendering/localization: `flutter/lib/ui/kit.dart`, `flutter/lib/l10n/vi.dart`.
- Backend coverage: `backend-go/internal/advisor/pipeline_progress_test.go`, `backend-go/internal/advisor/progress_prompt_test.go`, `backend-go/internal/advisor/rewrite_validation_test.go`, `backend-go/internal/httpapi/server_test.go`, and relevant `internal/llm` tests.
- Flutter coverage: `flutter/test/advisor_stream_test.dart`, `flutter/test/advisor_test.dart`, and focused chat widget tests.

### Architecture Diagram
The answer path continues to rewrite queries, retrieve evidence, and generate the answer with existing context. Progress no longer goes through a backend model or SSE event; Flutter animates its placeholder independently.

```mermaid
graph LR
C[Flutter request starts] -->|send question and context| R[Query rewrite]
C -->|while waiting| L[Local loading animation]
R --> S[Retrieval and answer]
S --> E[SSE answer or error]
E -->|stop animation and render result| C
```

### Risks
- Removing progress fields/events changes the internal SSE event contract; keep the answer/error stream and test it end to end.
- Removing rewrite `Steps` must not remove the rewritten queries or alter retrieval order and query coverage.
- The local animation must stop promptly after cancellation and must not affect Pet Chat or stored conversation messages.

# Testing

### Validation Approach
- Run focused Go pipeline, rewrite validation, HTTP SSE, and LLM builder/service tests; then run `go test ./...`.
- Run focused Flutter gateway, store, and chat widget tests; then run `flutter test` and `dart analyze` on affected files.

### Key Scenarios
- The answer pipeline works without a `ProgressGenerator`, retains query rewriting and structured answer context, and returns the same answer/error contract.
- No stage or step progress events are emitted; answer/error SSE and cancellation remain functional.
- Advisor loading text loops through the base label and one to four periods locally, then resets; it shows no backend-generated detail.
- Animation stops on success, error, user cancellation, timeout, and widget disposal; Pet Chat loading is unchanged.

# Previous Plan: Multi-Query Retrieval (Historical Implementation Reference)

The following plan records the earlier multi-query implementation. Its delivery checklist is historical and closed; live Qdrant evaluation was not run because the required environment was unavailable, and is recorded as a deferred follow-up rather than an open plan stage. It is retained as context only and is not part of this follow-up scope.

### Overview & Goals
Improve recall for broad, multi-part HIV-prevention questions by searching bounded English and Vietnamese query variants, while retaining evidence-only answers, guideline precedence, stable citations, and privacy guarantees. Show brief, language-matched progress messages while retrieval runs without exposing advice or answer content prematurely.

### Scope
- Update the rewrite prompt to return `standalone`, 2–4 complementary `queries`, bilingual `keywords`, `kind`, and 2–4 short `steps`; retain the existing fields and keep conversation history out of scope.
- Require at least one English and one Vietnamese query for relevant questions. Do not assume a country; preserve a country only when the user names one. Do not add an unstated regimen, medicine, or clinical fact.
- Keep the original question as an independent search anchor alongside up to four validated generated queries. Keep multi-query independently configurable from rewriting and reranking, defaulting off.
- Search generated queries against both English and Vietnamese material using the existing Qdrant dense+sparse hybrid retrieval and document-type filters; retain the user's-language search/fallback for the original question.
- Stream validated generated `steps` through the existing progress channel to the waiting UI. Emergency and unrelated requests receive no generated steps; fixed generic stage events remain distinct.
- Keep the generation contract `{answer, used}` and API answer shape `{answer, citations}` unchanged. Number passages only after final candidate selection.
- Handle urgent cases without waiting for retrieval. If evidence is insufficient, return a fixed, clinically reviewed deferral answer without asking the generator to fabricate citations.

### Acceptance Criteria
- Relevant rewrite output has 2–4 distinct queries, including English and Vietnamese; off-topic output has empty `queries` and `steps`. Queries preserve stated country, timing, anatomy, negations, and regimen details without inventing facts or retaining private placeholders.
- `steps` are in the question's language, contain 2–4 short messages of at most 60 characters, and contain no answer, advice, dose, number, reassurance, or private detail. They are empty for `EMERGENCY` and off-topic output.
- Invalid or failed rewrite output falls back to original-question retrieval; malformed or unsafe progress messages are dropped, and the existing fixed stage labels remain the fallback.
- Successful query result lists are fused deterministically; partial search failures do not discard successful lists, and total retrieval failure remains unavailable.
- The SSE client displays validated step messages in order while waiting; generic stage labels do not overwrite an active generated-step sequence, and fixed localized labels remain the fallback when steps are absent. Plain-response and older-server fallbacks continue to work, and generated text is never logged or persisted as telemetry.
- Compare multi-query on/off separately with reranking on/off using bilingual labeled questions. Enable each combination only if Recall@6 improves, urgent/missed-dose guideline cases do not regress, and p95 latency meets a limit set before evaluation.
- Prompt and fixed safety-message changes remain subject to the clinical review required by the existing prompt asset.

# Previous Technical Design (Historical Implementation Reference)

### Current Implementation
- `backend-go/internal/advisor/pipeline.go` owns rewrite → embed → Qdrant search → optional rerank → generation and citation guards. It uses small `Rewriter`, `Embedder`, `Searcher`, and `Reranker` interfaces; rewrite and rerank failures already fall back softly.
- `Rewrite` currently contains `Standalone`, `Keywords`, and `Kind`; `internal/llm/service.go` decodes that typed output using `prompts/rewrite.md`. `RewriteService.Rewrite` currently ignores its language argument.
- `internal/search/qdrant.go` performs dense+sparse hybrid retrieval and Qdrant RRF per call. The pipeline separately searches guideline and background document types and applies language fallback. `Passage.Score` is the hybrid result score, not a standalone dense similarity score.
- Progress currently uses fixed stage names in `internal/advisor/progress.go`; `internal/httpapi/server.go` streams them as SSE `stage` events. `flutter/lib/services/http_advisor_gateway.dart` allowlists those stage identifiers, and `flutter/lib/store/app_store.dart` maps them to localized waiting-bubble labels. No generated progress text crosses this boundary today.
- Qdrant points already include `document_id` from `data-pipeline/pipeline/qdrant_index.py`, but the Go `Passage` mapping does not expose it. The optional reranker accepts one query and one candidate list; current defaults cap candidates at 20 and return 5. `README.md` warns that reranker scores are heuristic and should not be thresholded until tuned.
- `REWRITE_ENABLED` is the existing pipeline switch; there is no multi-query flag. `ErrNoEvidence` currently becomes HTTP 422 through `internal/flows/flows.go` and `internal/httpapi/server.go`. The Flutter advisor gateway accepts an answer with an empty citations list; Help content already exists in `flutter/lib/content/help_topics.dart` and `flutter/lib/ui/screens/help_safety.dart`.
- `flutter/tool/evaluation/evaluate_zvec_retrieval.dart` demonstrates labeled retrieval-evaluation patterns, but measures the separate local Zvec index, not backend Qdrant.

### Key Decisions
- Keep fan-out and fusion inside `advisor.Pipeline.Ask`, as selected, rather than introducing a new retriever abstraction. Each call to `Searcher.Search` remains one existing dense+sparse Qdrant search; weighted RRF is applied across query results afterward.
- Start with the supplied values as tuning defaults: original query weight 2, generated query weight 1, RRF `k=60`, up to four generated queries, top 20 per query, top 30 rerank candidates, and six final passages. Keep the final count and generated query cap bounded by configuration or named constants.
- Search the original question with the user's requested language filter and use all-language retrieval for generated bilingual variants, so English/Vietnamese rewrites are not blocked by a single-language filter. Retain the current guideline/background filters and fallback behavior.
- Apply per-query timeouts under the existing advisor request deadline and bound concurrency. Preserve successful lists after individual failures; if no list succeeds, return unavailable, and if no passage meets a validated evidence floor, skip generation.
- Do not treat `Passage.Score` as a vector similarity floor. Calibrate a meaningful retrieval floor (and reranker floor, when enabled) before enforcing either; if dense similarity remains a requirement, expose it as a distinct score rather than reusing Qdrant's hybrid RRF score.
- Extend the existing progress context with a separate generated-step callback and SSE event; preserve fixed `stage` events for compatibility and fallback. Emit valid step strings in the model's order during retrieval; the Flutter waiting UI keeps the active step sequence visible instead of letting generic stage events overwrite it. Validate and bound step strings before streaming, suppress generated steps for emergency/off-topic rewrites, and never log or persist generated text.
- Preserve the no-history and no-sensitive-logging rules. Keep the response JSON shape unchanged; urgent and no-evidence responses use fixed answer text and no citations, directing the person to the existing Help screen/button.

### Data Models / Contracts
- Extend `advisor.Rewrite` with `Queries []string` (`json:"queries"`) and `Steps []string` (`json:"steps"`); retain `Standalone`, `Keywords`, and `Kind`. `queries` has 2–4 distinct bilingual variants for relevant requests and is empty off-topic; validate count, length, blank values, duplicates, language coverage, and use the original question alone if rewriting fails or is invalid.
- Validate `steps` as either empty for `EMERGENCY`/off-topic or 2–4 non-empty messages, each at most 60 Unicode characters, in the question's language. Drop the generated step set if validation fails; do not treat this validation as proof the content is medically safe.
- Add `DocumentID` to `advisor.Passage` and populate it from Qdrant's existing `document_id` payload for the per-document cap. Deduplicate by passage ID and conservatively normalized text.
- For a query list `q0…qn`, where `q0` is the original, fuse each passage rank with `sum(weight(q)/(60 + rank(q)))`, using weight 2 for `q0` and 1 for generated queries. Resolve ties deterministically; count each passage at most once per query result list.
- Preserve the existing SSE `stage` event. Add an SSE `step` event with a bounded `{"text":"…"}` payload and a corresponding optional gateway callback; the Flutter waiting bubble advances through generated steps in order and ignores generic stage updates while that sequence is active. Clear progress state when the answer/error arrives; do not add step text to chat history or analytics. Continue to accept existing stage events and plain-response fallbacks.
- Keep `GenOutput` `{answer, used}` and API `AskOutput` `{answer, citations}` unchanged. An urgent or fixed deferral response must cite no retrieved passage and must bypass the generator.

### Proposed Flow
1. Detect deterministic English/Vietnamese urgent phrases before retrieval; after rewrite, also honor `kind == EMERGENCY`.
2. Rewrite using the supplied HIV-prevention rules: preserve the user's meaning and named country, avoid assuming country/regimen/drug, produce 2–4 distinct queries including English and Vietnamese, and return no generated queries for off-topic input.
3. Validate queries and progress messages. Search the original question as an anchor; search each generated query concurrently across both document languages while retaining guideline/background filters. Emit validated `steps` in their generated order through the existing progress context during query work; keep the step sequence visible in Flutter despite later fixed stage events, and emit no generated steps for emergency/off-topic output.
4. Weighted-fuse lists, deduplicate, apply calibrated floors and the three-per-document limit, then reserve up to two eligible guideline passages within the final six.
5. If configured, rerank the top 30 fused candidates once against `standalone` (or the original question). On reranker error/timeout, keep fused order. Pass only the final numbered six to the existing generator and citation guard.

```mermaid
graph LR
U[Question] --> P[Advisor pipeline]
P --> W[Rewrite: queries and steps]
W --> Q[Validated bilingual queries]
Q --> S[Parallel Qdrant hybrid searches]
S --> F[Weighted RRF and selection]
F --> R[Optional single rerank]
R --> G[Numbered passages and guarded answer]
W --> V[Validated progress steps]
V --> H[SSE step event]
H --> C[Flutter waiting bubble]
P -->|urgent or no evidence| D[Fixed safe response]
```

### File Structure
- Update `backend-go/internal/advisor/prompts/rewrite.md`, `internal/advisor/pipeline.go`, `internal/advisor/progress.go`, and their tests for the bilingual query/step contract, validation, fan-out, fusion, and selection.
- Update `backend-go/internal/llm/service.go` and rewrite service tests for decoding `queries` and `steps`, and ensure the prompt receives the appropriate language context.
- Update `backend-go/internal/httpapi/server.go` and HTTP tests to stream validated `step` events while retaining existing `stage`, `answer`, and `error` events.
- Update `flutter/lib/services/advisor_gateway.dart`, `flutter/lib/services/http_advisor_gateway.dart`, and `flutter/lib/store/app_store.dart` plus tests to parse/render progress text safely; keep static localized stage labels as fallback and do not persist step text.
- Update `backend-go/internal/search/qdrant.go` for `document_id` mapping; update `internal/config/config.go`, `cmd/advisor/main.go`, and `README.md` for the independent flag and initial limits.
- Update `internal/flows/flows.go` and `internal/httpapi` tests for fixed no-evidence/urgent answers while retaining the API JSON shape.
- Add a backend evaluation command and a synthetic labeled dataset under `backend-go/cmd` and `backend-go/internal/advisor/testdata`; keep real user text out of fixtures and telemetry.

### Risks
- The current advisor prompt is marked for clinical review (`OPEN-6`); query wording and any emergency/no-evidence message changes require clinical review before activation.
- Cross-language retrieval can add latency or bias toward the wrong country's guidelines; preserve named jurisdictions, do not infer one, test English/Vietnamese result coverage, and retain source precedence.
- Generated progress text can accidentally echo personal details or violate the no-advice constraint. Apply strict schema/length/control-character validation, suppress invalid steps, rely on the app's existing redaction, and never log or persist the text; prompt instructions alone are not a guarantee.
- Multilingual phrase matching can miss no-diacritic Vietnamese or over-trigger; test positive and negative cases, and keep the Help direction conservative.
- Query fan-out increases embedding/search cost and may exceed the current advisor deadline; enforce caps, bounded concurrency, and per-operation timeouts.
- Live shadow logging of per-question query or passage identifiers conflicts with the documented privacy rules. Validate passage-set differences with the synthetic benchmark and retain only aggregate production telemetry.

# Previous Testing Plan (Historical Implementation Reference)

### Validation Approach
- Add rewrite service tests for the prompt contract: 2–4 distinct queries with English and Vietnamese coverage, preserved meaning/country details, no invented regimen or medicine, bilingual keywords, and empty queries/steps for unrelated questions.
- Test `steps` language, count, 60-character limit, emergency/off-topic suppression, malformed output rejection, control-character handling, and absence of step text in logs or persisted app events.
- Add unit tests around rewrite validation, pure weighted RRF, deterministic ties, duplicate passage/document handling, and final selection.
- Extend pipeline tests for original-query anchoring, maximum query count, all-language generated-query searches, partial versus total search failure, context cancellation/timeouts, reranker on/off/error behavior, ordered step emission, and preservation of final passage numbering and citations.
- Test HTTP SSE compatibility for existing `stage` events and the new bounded `step` event; verify Flutter accepts only valid step messages, displays them only while waiting, and falls back to fixed localized labels when absent or invalid.
- Test urgent English, Vietnamese, and no-diacritic phrases to ensure the fixed Help-directed response bypasses retrieval/generation and emits no generated steps. Test that off-topic output emits no generated steps, and an empty/under-floor result bypasses generation and returns the fixed deferral without citations.
- Build a synthetic bilingual benchmark of 80–100 questions labeled with relevant Qdrant passage IDs; include missed doses, recent exposure, side effects, multi-part questions, named-country and no-country variants, spelling/no-diacritic variants, off-topic cases, and adversarial prompt text. Keep roughly one third held out.
- Run all four combinations: multi-query off/on × reranker off/on. Compare Recall@6, MRR, and p95 latency by language and question type; review every regression and confirm urgent/missed-dose questions retain the correct guideline passage.
- Verify logs contain timing and aggregate counts only, never raw questions, generated queries, progress text, passage text, prompts, or answers.

# Previous Delivery Steps (Historical; implementation closed, live evaluation deferred)

### ✓ Step 1: Prepare the Qdrant retrieval baseline
The reproducible bilingual benchmark dataset and runner are ready; this preparation stage is complete, while live measurements were not run because the workspace lacked Qdrant and model credentials.

- Add 80–100 synthetic or clinician-authored benchmark questions with relevant passage IDs; include Vietnamese and English, urgent/missed-dose cases, multi-part questions, spelling variants, named-country/no-country cases, and off-topic cases.
- Add a backend evaluation runner that measures Recall@6, MRR, and p95 latency by language and question type.
- Hold out roughly one third of cases. Live baseline measurements were not run because the initialized Qdrant collection and model credentials were unavailable; keep results unreported and treat execution as a deferred follow-up.

### ✓ Step 2: Extend the rewrite prompt and typed output
The rewrite service returns validated bilingual queries and safe progress steps while retaining its current standalone, keyword, and kind fields.

- Update `backend-go/internal/advisor/prompts/rewrite.md` with the supplied country-neutral rules, topic-specific query angles, English/Vietnamese terminology, preservation/no-invention constraints, and empty-list rules for emergency/off-topic `steps` and off-topic `queries`.
- Add `Queries []string` and `Steps []string` to `advisor.Rewrite`; update `internal/llm/service.go` and rewrite tests to decode and validate the new response fields and use the request language context appropriately.
- Validate generated query count/language coverage/duplicates/length and step count/rune length/content bounds; malformed rewrite falls back to original-only retrieval and fixed stage text.
- Add `MULTI_QUERY_ENABLED` to `internal/config/config.go`, wire it in `cmd/advisor/main.go`, document it in `README.md`, and keep it off by default and independent from rewrite/reranker flags.

### ✓ Step 3: Implement bounded bilingual search and weighted fusion
When enabled, the advisor searches the original plus validated rewrites and produces a deterministic fused candidate list across both document languages.

- In `internal/advisor/pipeline.go`, run per-query embedding and existing guideline/background Qdrant searches with bounded concurrency, per-search timeouts, and the overall advisor deadline; search the original using the user's language and generated variants across English and Vietnamese.
- Preserve successful result lists when individual query searches fail; use the original-only fallback for rewrite failures and return unavailable only when all required retrieval attempts fail.
- Implement weighted RRF as a deterministic pure function using original weight 2, generated-query weight 1, and `k=60`; retain the existing dense+sparse hybrid RRF inside each `Searcher.Search` call.
- Deduplicate by passage ID and conservatively normalized text, and keep logs limited to aggregate counts and timings.

### ✓ Step 4: Stream rewrite progress steps to the waiting UI
Validated non-emergency, on-topic progress steps appear in order while the advisor performs retrieval, and generic stage events cannot overwrite the active step sequence.

- Add a separate step callback in `backend-go/internal/advisor/progress.go`; have `pipeline.go` emit validated steps in order while query work proceeds, while preserving fixed stage events.
- Extend `backend-go/internal/httpapi/server.go` and its tests with a bounded SSE `step` event; keep existing `stage`, `answer`, and `error` events compatible and do not include step text in logs.
- Update `flutter/lib/services/advisor_gateway.dart`, `http_advisor_gateway.dart`, and `flutter/lib/store/app_store.dart` to validate and display step text only in the waiting bubble, advance through the ordered steps without generic-stage overwrites, clear progress on completion/failure, avoid chat-history/analytics persistence, and retain localized fixed-stage fallback behavior.
- Test that emergency and off-topic rewrites emit no generated steps, malformed step events are ignored, and non-streaming/older-server fallback remains functional.

### ✓ Step 5: Apply candidate limits and safety fallbacks
The fused list is safely selected and the advisor can return urgent or no-evidence guidance without unsupported generation.

- Map Qdrant `document_id` into `advisor.Passage`; limit selection to three passages per document and six total, reserving up to two eligible guideline passages.
- Rerank at most 30 fused candidates once against `standalone` (or the original question), return six, and preserve fused order on reranker failure or timeout; number passages only after selection.
- Calibrate retrieval and reranker floors before hard enforcement; never use the current hybrid RRF score as a dense-similarity score or select a guideline below the applicable floor.
- Add deterministic English/Vietnamese urgent phrase checks before retrieval and honor `kind == EMERGENCY` after rewrite. Return a fixed, clinically reviewed Help-directed answer for urgent cases and a fixed deferral answer when evidence is insufficient; preserve the `{answer, citations}` response shape with no unsupported citations.
- Update flow/API/pipeline tests for fixed responses, suppressed generated steps, and confirmation that the generator is not called for urgent or evidence-free requests.

### ✓ Step 6: Supersede evaluation-gated rollout with mandatory RAG-Fusion
The rollout decision is complete: RAG-Fusion is mandatory, and unavailable live retrieval measurements are explicitly deferred rather than blocking closure of this plan.

- Record that the held-out 2×2 benchmark was not run; live Recall@6, MRR, p95 latency, and category breakdowns remain unmeasured.
- Replace the old enable-only-if-benchmark-passes policy and independent `MULTI_QUERY_ENABLED` rollout switch with the mandatory RAG-Fusion decision recorded in the current plan above.
- Keep the optional reranker as a separate comparison; live benchmark execution remains a future follow-up when its required Qdrant and model services are available.

# Historical Delivery Steps (Completed Answer-Progress Work)

### ✓ Step 1: Add the answer checklist and constrained status-generation contract
The advisor has an explicit private answer checklist and a typed status-only model operation without changing the final answer schema.

- Update `backend-go/internal/advisor/prompts/system.md` with an internal safety/evidence checklist and an explicit rule never to emit its reasoning or an `analysis` field.
- Add `backend-go/internal/advisor/prompts/progress.md` and typed progress output for short, neutral user-facing summaries based on the redacted question, language, and selected passages.
- Add the progress-generation interface and operation in `backend-go/internal/advisor` and `backend-go/internal/llm/service.go`; register its profile through `internal/llm/builder.go`.
- Add prompt, schema, and service tests proving status output is separate from `GenOutput{Answer, Used}`.

### ✓ Step 2: Run status generation between retrieval and answer generation
The pipeline emits a validated evidence-review status immediately before starting guarded answer generation; the waiting UI keeps showing it while the answer call runs, while failures and fixed safety paths retain existing behavior.

- Inject the status operation from `cmd/advisor/main.go` and call it in `advisor.Pipeline.Ask` only after final passage selection; emit accepted status text before calling `Generator.Generate`, so Flutter can display it while the answer call runs.
- Bound the call by the existing request context; validate language, count, length, duplicates, privacy, and non-advisory wording before forwarding accepted statuses through `ReportStep`.
- Skip the call for urgent/no-evidence responses; on model error, timeout, or invalid output, continue answer generation with the existing localized stage fallback.
- Add pipeline tests for event ordering, selected-passage inputs, fallback behavior, and unchanged citations and `{answer, used}` output.

### ✓ Step 3: Verify streamed progress and temporary Flutter behavior
Users see only validated status summaries in the existing waiting bubble, and they disappear without affecting persisted chat or answer data.

- Extend `backend-go/internal/httpapi/server_test.go` to confirm accepted statuses use the existing `step` SSE event before the answer and rejected statuses do not stream.
- Extend `flutter/test/advisor_stream_test.dart` and `flutter/test/advisor_test.dart` for language validation, display order, fixed-stage fallback, cleanup on success/error, and non-persistence.
- Verify urgent and no-evidence fixed responses remain unchanged and no internal reasoning, status text, question, passage, or answer is added to logs or analytics.

# Delivery Steps

### ✓ Step 1: Make RAG-Fusion the mandatory Advisor pipeline
Every in-scope Advisor request uses rewrite-driven query fan-out and weighted RRF, with the existing resilience paths preserved.

- Remove `MultiQueryEnabled` and the single-query branch from `backend-go/internal/advisor/pipeline.go`.
- Always build searches from the original question and validated rewrite variants, then fuse successful result lists with the existing weights and RRF constant.
- Preserve rewrite failure/invalid-output fallback, partial search success, request cancellation, emergency/off-topic handling, and optional post-fusion reranking.
- Update `backend-go/internal/advisor/pipeline_test.go` for the unconditional RAG-Fusion path and its existing fallback/safety scenarios.

### ✓ Step 2: Remove retrieval opt-outs and align evaluation/configuration
Serving, deployment, tests, documentation, and retrieval evaluation expose RAG-Fusion as the sole normal retrieval mode.

- Remove `RewriteEnabled` and `MultiQueryEnabled` from `backend-go/internal/config/config.go`; update related config tests.
- Always wire `rewriteService` in `backend-go/cmd/advisor/main.go` and `cmd/advisor/stack_integration_test.go`; verify integration coverage.
- Remove the `MULTI_QUERY_ENABLED` Compose variable and revise `backend-go/README.md` to document mandatory RAG-Fusion and the evaluator's remaining reranker comparison.
- Remove `-multi-query` and multi-query on/off report state from `backend-go/cmd/retrieval-eval/main.go`; always wire the rewrite service and update evaluator tests/output.
- Run focused tests and `cd backend-go && go test ./...`; run the synthetic retrieval evaluation when its required services and credentials are available.

### ✓ Step 3: Align design decisions and project documentation
Document mandatory RAG-Fusion and the local-only Advisor loading animation consistently in the README and relevant `docs/` references.

- Review repository guidelines and documentation for stale retrieval-mode or progress-generation claims.
- Update the architecture/design decision and relevant README/`docs/` descriptions without changing runtime behavior.
- Check the documentation diff and search for conflicting claims.

<!-- Previous plan history retained below; not part of this proposal.