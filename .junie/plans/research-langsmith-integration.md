---
sessionId: session-261210-094322-y3t1
---

# Requirements

### Overview & Goals
Produce a feasibility recommendation for tracing live Go advisor requests and Flutter chat activity to LangSmith through separate export paths: Go/Genkit direct OTLP, and Flutter through a separate authenticated collector. This is a research/design deliverable only; it does not implement instrumentation or upload traces.

### Scope
- **In scope:** Verify Go Genkit/OTLP compatibility; assess Flutter’s existing local trace events, client-visible remote request spans, Dart/Flutter OTLP support, collector authentication and forwarding, trace correlation, deployment, cost/volume controls, and security/privacy prerequisites for full-content traces.
- **Out of scope:** Instrumenting the Python data pipeline, changing model providers, modifying application code, embedding LangSmith credentials in the Flutter app, or enabling production trace export.

### Acceptance Criteria
- Recommend whether Go can use direct OTLP export and whether Flutter traces can be exported through a separate authenticated collector on the app’s supported platforms.
- Identify potential trace content—including user questions, redacted prompts, retrieved excerpts, generated answers, client request metadata, and errors—and assess LangSmith region, access, retention/deletion, and contractual requirements before any full-content production use.
- Provide a go/no-go recommendation, required configuration and operational controls, and a staged validation outline. No real user content is sent as part of this study.

# Technical Design

### Current Implementation
- `backend-go/internal/flows/flows.go` defines the `advisorAsk` Genkit flow around `advisor.Pipeline.Ask`; `backend-go/internal/advisor/pipeline.go` documents the rewrite → embed/search → optional rerank → generate → guard path. `AskInput`, `Passage.Text`, and generated `AskOutput` contain content that could appear in traces.
- `backend-go/internal/llm/builder.go` calls `genkit.Init`; `backend-go/cmd/advisor/main.go` builds models before serving and currently has no OpenTelemetry exporter or telemetry-provider shutdown. `backend-go/go.mod` pins Genkit `v1.14.0` and includes OpenTelemetry dependencies indirectly, so exact compatibility remains a research checkpoint.
- `backend-go/internal/config/config.go` refuses `GENKIT_ENV=dev` in production because Genkit’s development trace store retains prompts and answers. `backend-go/internal/llm/chat_model.go` warns not to add telemetry without redaction, while the pipeline says it never logs or keeps questions, passages, or answers.
- Flutter’s `lib/services/edge_advisor_gateway.dart` runs local redaction, retrieval, and generation, and emits structured events through `lib/services/llm_trace.dart`. That writer currently logs locally through `developer.log`; prompt/answer text is excluded by default but can be included with `LLM_TRACE_CONTENT` at build time.
- Flutter’s `lib/services/http_advisor_gateway.dart` sends a redacted question and summary to the Go API and sees only client-side request/response behavior; the Go service owns remote retrieval and generation spans. `flutter/pubspec.yaml` has no OpenTelemetry or LangSmith dependency.
- `docker-compose.yml` explicitly passes API environment variables to the Go service. The selected candidate keeps Go’s direct OTLP export separate from Flutter’s authenticated collector path; LangSmith credentials must remain outside the Flutter binary, including web builds.

### Key Decision
Evaluate the Go service’s existing Genkit spans with a direct OpenTelemetry/OTLP exporter to LangSmith. Evaluate Flutter event export through a separate authenticated collector that owns forwarding credentials; do not send LangSmith credentials from the app. Avoid duplicate manual Go spans unless compatibility research reveals a gap. Keep production export disabled until security/privacy approval, especially for full-content traces.

### Proposed Changes
No source files are changed for this research task. Verify the supported Go OTLP protocol/endpoint, authentication/project headers, Genkit attribute mapping, and shutdown flushing. Separately assess Flutter’s Dart/Flutter trace-library and platform support, mapping of existing local events to OTLP, collector authentication, offline behavior, trace correlation, client-visible HTTP spans, and the sensitive content that could be exported. Recommend the smallest implementation and deployment changes only if the study concludes that either path is viable.

### Architecture Diagram
```mermaid
graph LR
A[Flutter EdgeAdvisor] --> B[Local LlmTrace events]
B --> C[Authenticated Flutter collector]
C --> E[LangSmith]
F[Flutter HttpAdvisorGateway] --> C
G[Go HTTP API and Genkit] --> H[Direct OTLP exporter]
H --> E
```

### Risks
Flutter traces can expose redacted user questions, retrieved clinical excerpts, model prompts, generated answers, and potentially build/runtime metadata. Direct app-to-LangSmith export would expose a reusable credential; the collector must authenticate clients and prevent abuse while keeping forwarding credentials server-side. The study must establish applicable contractual, regional, retention, deletion, access-control, and incident-response requirements; if these cannot be met, recommend metadata-only or no production export rather than treating full-content tracing as approved.

### References
- [Genkit Go local observability](https://genkit.dev/docs/go/local-observability)
- [LangSmith OpenTelemetry tracing](https://docs.langchain.com/langsmith/trace-with-opentelemetry)

# Testing

### Validation Approach
- Confirm the project’s installed Genkit/OpenTelemetry versions and current LangSmith OTLP requirements against official documentation.
- Verify Flutter/Dart tracing library maturity, OTLP exporter behavior, and support across the Flutter targets in this project; inspect the current `LlmTrace` event and content gates.
- Trace existing Go and Flutter request paths to enumerate captured inputs, outputs, retrieved excerpts, metadata, and errors; use synthetic examples only, never real user data.
- Document collector authentication, credential isolation, trace correlation, offline delivery behavior, project selection, retention/deletion and privacy approvals; this study does not claim that a live trace has been sent.

# Delivery Steps

###   Step 1: Verify direct Genkit-to-LangSmith OTLP compatibility
The study establishes whether the existing Go/Genkit trace path can export directly to LangSmith without replacing Genkit or duplicating spans.
- Check the pinned Genkit version and OpenTelemetry dependency versions in `backend-go/go.mod` against current official Genkit and LangSmith documentation.
- Review `backend-go/internal/flows/flows.go`, `backend-go/internal/llm/builder.go`, and `backend-go/cmd/advisor/main.go` to locate trace creation, provider initialization, and graceful shutdown.
- Record supported OTLP protocol, endpoint, authentication/project headers, trace mapping, exporter failure behavior, and compatibility caveats.

###   Step 2: Assess Flutter trace capture and collector feasibility
The study determines which Flutter chat events can be exported safely through a separate authenticated collector on the app’s supported platforms.
- Review `flutter/lib/services/edge_advisor_gateway.dart` and `flutter/lib/services/llm_trace.dart` to map local pipeline stages, current metadata-only defaults, and the `LLM_TRACE_CONTENT` gate.
- Review `flutter/lib/services/http_advisor_gateway.dart` and `flutter/pubspec.yaml` to identify client-visible request spans, platform targets, and Dart/Flutter OTLP dependency gaps.
- Evaluate collector authentication, server-side LangSmith credentials, event/OTLP mapping, trace correlation with Go requests, offline buffering, and platform-specific constraints.

###   Step 3: Assess content safeguards and deliver the recommendation
A written go/no-go recommendation defines safe next steps for the separate Go and Flutter export paths.
- Enumerate potential questions, rewritten/redacted prompts, retrieved passages, model inputs/outputs, client request metadata, and errors across `backend-go/internal/advisor/pipeline.go` and the Flutter gateway path.
- Review LangSmith region, retention/deletion, access controls, contractual obligations, operational volume/cost, sampling, and safeguards; keep full-content production export behind explicit approval.
- Specify proposed configuration/deployment touchpoints in `backend-go/internal/config/config.go`, `backend-go/cmd/advisor/main.go`, `flutter/lib/services/llm_trace.dart`, `.env.example`, and `docker-compose.yml` without editing them.
- Provide a synthetic-data validation outline for content filtering, collector authentication, no-export defaults, trace correlation, offline behavior, and graceful shutdown; do not send real user content.