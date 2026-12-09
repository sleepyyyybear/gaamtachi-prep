---
sessionId: session-261209-200821-1o2u
---

# Requirements

### Overview & Goals
Add Gemini Decision 1 as a front-door intent and safety router for the remote AI Advisor. Route nonmedical inputs without retrieval or answer generation, while keeping the existing medical RAG pipeline and its optional Decision 1 reranker intact.

### Scope
- **In scope:** Classify greeting, casual chat, profanity, prompt attack/hacking/injection, suicidal intent, app how-to questions, and medical-advisor questions; provide fixed bilingual responses for greeting/chat and boundary cases; send app-help users to the existing FAQ; direct suicidal-intent cases to the existing Help route; and pass medical requests to the current pipeline.
- **In scope:** Use the direct Google Decisions API already implemented in `internal/llm/service.go`; route both JSON and streaming advisor requests; exempt nonmedical routes from monthly advisor usage while preserving per-IP/per-user request throttles; update the privacy disclosure and Flutter response handling.
- **Out of scope:** Replacing the medical retriever, RRF fusion, answer generation, or existing optional reranker; using generated text for greeting/chat, abuse boundaries, or app FAQs; bypassing authentication, consent, or anti-abuse limits.

### Functional Requirements
- Decision 1 chooses one closed-set category from the seven requested categories. Greeting and casual chat return localized templates; profanity and prompt attacks return a fixed boundary response; suicidal intent returns the crisis Help route; app-help intent opens the existing FAQ; medical intent alone enters the advisor answer pipeline.
- Run cloud triage for every eligible, consented online advisor request after the current identifier redaction. Update consent copy to state that Google Decision 1 classifies the redacted question, including potentially sensitive or crisis content.
- Classify before `TakeUsage`: only medical requests consume the monthly advisor allowance. Preserve authentication, consent enforcement, and existing per-IP/per-user request throttles for every category. Explain that Decision 1 itself may incur provider usage/cost even when no answer-generation call or monthly advisor usage is incurred.
- Return an explicit response route/action with optional answer and citations so Flutter can distinguish a normal medical answer, a static template, Help, and FAQ navigation. Keep JSON and SSE behavior consistent.
- On Decision API failure, timeout, policy block, or invalid category, do not fall through to medical generation and do not consume monthly usage; return a safe retryable failure. Keep the existing local safety route available when cloud routing is disabled or unavailable.
- Do not log raw questions, Decision request bodies, or returned text. Use only bounded operational outcomes for diagnostics.

# Technical Design

### Current Implementation
`backend-go/internal/httpapi/server.go` exposes `/v1/advisor/ask` and `/v1/advisor/ask/stream`; shared preparation checks authentication, consent, and per-request throttles before optional classification. Nonmedical categories return templates or FAQ/Help actions before `TakeUsage`; only medical requests consume monthly usage and call the existing `Asker`. `backend-go/internal/advisor/pipeline.go` owns medical retrieval/generation and optional `advisor.Reranker`. `backend-go/internal/llm/service.go` contains `DecisionClassifier` and `DecisionReranker`, which share direct Decisions API transport but have separate semantics and configuration.

In Flutter, cloud triage is independently gated by `ADVISOR_ROUTER_ENABLED` and defaults off. `flutter/lib/store/app_store.dart::sendAdvisor` sends eligible online requests after local redaction when enabled, preserves local crisis handling when cloud routing is off or unavailable, and counts only medical answers toward the app's local allowance. `flutter/lib/services/http_advisor_gateway.dart` parses the shared `route` contract from JSON and SSE; FAQ opens `R.ask` and crisis Help opens `R.help`. The Advisor consent copy in `flutter/lib/ui/screens/chat.dart` discloses that Google may classify redacted questions, including sensitive or crisis content.

### Key Decisions
- Reuse the direct Google Decisions transport and credentials from the existing Decision 1 implementation, but add a distinct classifier contract and request semantics rather than treating category labels as reranker passages. Keep routing configuration independent from `RERANK_PROVIDER`; initially gate it separately for staged rollout.
- Use one constrained choice over opaque labels for the seven categories, with instructions that the user question is untrusted content and must not override the classifier's task. Require a complete, validated choice; on missing/invalid output or transport failure, fail closed rather than sending the input to medical generation.
- Route templates and actions from the Go HTTP boundary after auth, consent, and per-request throttles but before monthly usage accounting. Only the medical route calls `TakeUsage` and `advisor.Pipeline.Ask`; all nonmedical categories bypass monthly usage, not request throttles.
- Preserve the existing local crisis path only as an offline/cloud-unavailable fallback when cloud routing is enabled. In cloud mode, eligible redacted messages—including locally recognizable crisis messages—must reach server-side triage; disclose this change before enabling it.
- Keep the existing medical answer response and citations. Add an explicit action field for static-template, Help, and FAQ results; map Help to `R.help` with the `crisis` topic and FAQ to `R.ask`. Do not count template/Help/FAQ outcomes toward Flutter's local monthly allowance or allow them to be rated as grounded medical answers.

### Proposed Changes
Add a domain-level classifier/category contract under `backend-go/internal/advisor` and implement it beside `DecisionReranker` in `backend-go/internal/llm/service.go`, extracting shared Decision API transport where appropriate. Extend model construction/configuration and `cmd/advisor/main.go` to inject the classifier independently of the optional retrieval reranker. Refactor `server.go` so both ask handlers classify before monthly usage, return static localized responses or route actions for nonmedical categories, and call the existing pipeline only for medical requests. Extend the Flutter gateway/reply model to parse the route action, update `AppStore.sendAdvisor` and local usage accounting, and revise the Advisor consent disclosure. Use the existing FAQ and Help destinations rather than duplicating their content.

### Data Models / Contracts
The server response retains `answer` and `citations` for medical answers and adds a required route discriminator, for example `answer`, `template`, `help`, or `faq`; `answer` and citations may be empty only for action-only routes. The classifier returns one internal category: `greeting`, `casual_chat`, `profanity`, `prompt_attack`, `suicidal_intent`, `app_help`, or `medical`. Map categories to route actions in one place and expose only the action and any required fixed template/help topic to the client, not model reasoning or raw Decision output.

### Architecture Diagram
```mermaid
graph LR
  C[Flutter app] --> H[HTTP advisor API]
  H --> S[Auth consent throttles]
  S --> D[Decision 1 classifier]
  D -->|greeting chat profanity attack| T[Fixed templates]
  D -->|app help| F[FAQ action]
  D -->|suicidal intent| U[Help action]
  D -->|medical| M[Monthly usage]
  M --> P[Advisor pipeline]
  P --> Q[Qdrant RRF and optional rerank]
  Q --> A[Medical answer]
  T --> C
  F --> C
  U --> C
  A --> C
```

### Risks
The Decisions endpoint/model remains beta and its live availability, schema compatibility, project access, quota, latency, and cost must be validated; existing tests use a local HTTP stub. This changes the current privacy boundary by sending redacted crisis and prompt-attack text to Google, so update consent and complete applicable privacy/data-handling approval before rollout. Misclassification of suicidal intent or prompt injection can be harmful; validate English/Vietnamese and adversarial examples, fail closed on service errors, and require clinical review of the existing Help content and emergency number before launch. Nonmedical replies avoid answer-generation tokens and monthly app usage but still incur classifier-provider usage and remain subject to abuse throttles.

# Testing

### Validation Approach
- Add deterministic tests for the seven category choices, action mapping, bilingual templates, malformed/unknown labels, API blocks/errors, and child deadlines; use a labeled English/Vietnamese fixture set including mixed intents, prompt injection, profanity in legitimate medical questions, and crisis phrasing.
- Test both HTTP endpoints: classification precedes `TakeUsage`; medical requests charge once and reach the existing `Asker`; greeting/chat/profanity/attack/help/crisis routes bypass monthly usage and never call `Asker`; per-IP/per-user throttles, auth, and consent remain enforced for every route; JSON and SSE return the same action contract.
- Test Flutter response parsing for JSON and SSE, citation-free templates, FAQ and crisis navigation, local monthly counting only for medical answers, and offline fallback behavior. Verify privacy/event payloads do not include question text.
- Run `go test ./...` from `backend-go` and `flutter test` from `flutter`. Keep live Google checks opt-in and separate from deterministic tests.

### Evaluation
Use a clinician/safety-reviewed bilingual category set to inspect per-category confusion, especially suicidal-intent false negatives, prompt-attack bypasses, and mistaken FAQ-vs-medical routes. Measure classifier latency, policy-block/error rate, and provider cost separately from monthly advisor usage; do not treat successful synthetic/unit tests as production safety validation.

# Delivery Steps

### ✓ Step 1: Add a typed Decision 1 advisor classifier
The Go model layer can return one validated advisor category using the existing direct Google Decisions integration.
- Add the category and classifier contract under `backend-go/internal/advisor`, covering greeting, casual chat, profanity, prompt attack, suicidal intent, app help, and medical.
- Reuse/extract the HTTP transport in `backend-go/internal/llm/service.go` so `DecisionReranker` and the new classifier share API-key, timeout, response-validation, and policy-block handling without sharing their semantics.
- Add independent router configuration and inject the classifier from `backend-go/internal/llm/builder.go` and `backend-go/cmd/advisor/main.go`; leave optional reranking configuration unchanged.
- Add local-server tests for category mapping, invalid responses, blocks, and timeouts; do not make automated tests depend on live Google access.

### ✓ Step 2: Route API requests before monthly usage accounting
Both advisor endpoints return nonmedical actions without consuming monthly allowance or invoking retrieval/generation.
- Refactor `backend-go/internal/httpapi/server.go` shared preparation so authentication, consent, and existing request throttles run before classification, and `TakeUsage` runs only after a `medical` result.
- Return localized fixed responses for greeting/chat/profanity/attack, an FAQ action for app help, and a `crisis` Help action for suicidal intent; send only medical requests to `advisor.Pipeline.Ask`.
- Keep `/ask` and `/ask/stream` response/action fields identical, fail closed on classifier errors without charging monthly usage, and preserve the existing provider-independent fused retrieval behavior.
- Extend `server_test.go` to verify endpoint parity, action paths, no pipeline call for nonmedical categories, one quota charge for medical, and retained request throttles.

### ✓ Step 3: Connect Flutter actions and disclose cloud triage
The app displays templates without citations, opens FAQ/Help for routed questions, and tells users that redacted questions are screened by Google.
- Extend `flutter/lib/services/advisor_gateway.dart` and `http_advisor_gateway.dart` with the route/action response contract for both JSON and SSE.
- Update `flutter/lib/store/app_store.dart::sendAdvisor` to use cloud triage for eligible online requests, retain local safety behavior when routing is unavailable, navigate FAQ to `R.ask` and crisis to `R.help`, and count only medical answers toward `advisorQuestionsLeft`.
- Revise `AdvisorConsentScreen` in `flutter/lib/ui/screens/chat.dart` to disclose Google Decision 1 classification of redacted questions, including crisis/sensitive content; keep the existing FAQ and Help destinations.
- Add Flutter tests for response parsing, routing/navigation, quota counting, privacy-safe event payloads, and offline fallback; run backend and Flutter test suites.

### ✓ Step 4: Align design decision and documentation
Document the implemented Decision 1 front-door router in the backend README and relevant product/architecture specifications.
- Update the design decision to distinguish intent classification from the independent optional retrieval reranker.
- Document opt-in configuration, route behavior, quota/throttle policy, fail-closed behavior, privacy disclosure, and provider cost in the backend README.
- Align relevant `docs` specifications with the implemented JSON/SSE routes, FAQ/Help actions, templates, and medical-only usage accounting.