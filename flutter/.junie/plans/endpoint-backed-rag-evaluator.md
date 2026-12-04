---
sessionId: session-261203-132243-l39z
---

# Requirements

### Overview & Goals
Replace the evaluator’s local Qwen and EmbeddingGemma GGUF inference with one shared OpenAI-compatible endpoint, so FAQ and custom-dataset evaluations run from the terminal without building or launching a Flutter macOS app.

### Scope
- Keep `EdgeAdvisorGateway`, the existing app routing/safety flow, local Zvec retrieval, FAQ/dataset inputs, sampler controls, per-round logs, incremental JSONL, and aggregate JSON report.
- Remove the Flutter macOS platform runner and its evaluation host/launcher.
- Read the shared endpoint base URI from `OPENAI_API_URL`, and use separate chat/embedding model IDs plus optional bearer authentication from `OPENAI_API_KEY`; remove evaluator-only GGUF downloads and local inference requirements.
- Make no edits to `lib/` or app runtime behavior. Preserve native dependencies required by Android/iOS and the Zvec runtime required by the terminal CLI.

# Technical Design

### Current Implementation
`tool/evaluation/evaluate_local_rag.dart` runs examples through `EdgeAdvisorGateway` and `ZvecRagKnowledgeService` using tool-local OpenAI-compatible adapters. It records per-query errors, prints input/output, flushes optional JSONL, and writes the aggregate report. The evaluation sources are grouped under `tool/evaluation/`; tests remain under `test/`.

### Key Decisions
- Use one shared OpenAI-compatible base URI from `OPENAI_API_URL` and fail early with a clear message if it is missing or invalid. Treat the URI as the API version root (for example, `https://host.example/v1`), normalize trailing slashes, then append `chat/completions` and `embeddings` without duplicating `/v1`. Use separate model IDs for chat and embeddings and optional `OPENAI_API_KEY` bearer authentication; never place credentials in reports or source.
- Implement the existing `LocalLlmEngine` and `EmbeddingModel` contracts in `tool/evaluation/` and pass those adapters to the unchanged `EdgeAdvisorGateway` and Zvec service. This preserves application routing, prompts, and output safety without editing `lib/`.
- Preserve EmbeddingGemma query formatting (`task: search result | query: ...`), the manifest’s canonical embedding identity and 768-dimensional vector contract, and the current inference settings. Pass standard OpenAI generation fields; document `top_k`/`min_p` as endpoint-specific extensions.
- Remove the Flutter macOS runner, but retain the Mac terminal CLI and its Zvec dynamic-library resolution/bootstrap; these are independent of the app host.

### Proposed Changes
Replace local model construction and GGUF file checks/downloads in the evaluator with tool-local HTTP adapters. Read the shared base URI from `OPENAI_API_URL`, validate it as an absolute HTTP(S) URI, and append `chat/completions` or `embeddings` to the normalized `/v1` API root. Configure separate model IDs, request timeouts, and optional `OPENAI_API_KEY` authentication. Validate API responses and embedding dimensions; record endpoint/network failures as per-query errors so later cases and incremental output continue. Keep the existing collection-bundle resolution, dataset/FAQ parsing, gateway invocation, and report schemas.

### File Structure
- Keep `tool/evaluation/evaluate_local_rag.dart`: read and validate `OPENAI_API_URL`, configure model IDs, wire tool adapters, and remove GGUF/local-llama setup.
- Keep the tool-local OpenAI-compatible adapter and evaluator support files in `tool/evaluation/`.
- Add endpoint adapter tests, using a local mock HTTP server.
- Remove `tool/evaluate_local_rag_host.dart`, `tool/run_local_rag_macos.dart`, and the `macos/` Flutter runner tree.
- Update `tool/README.md` with terminal CLI setup, endpoint configuration, and commands; update `analysis_options.yaml` to remove the obsolete macOS exclusion if the runner directory is deleted.

### Risks
OpenAI-compatible servers vary in accepted sampling extensions and embedding response behavior. Validate required response fields and vector dimensions, keep provider-specific sampler fields explicit, and surface actionable per-query errors rather than silently accepting incompatible responses.

# Testing

### Validation Approach
- Test chat and embedding adapters against a local mock HTTP server, including request paths, model IDs, role/message mapping, auth headers, sampler fields, EmbeddingGemma query prefix, response parsing, dimension checks, server errors, and timeouts.
- Test endpoint URI resolution: missing/invalid `OPENAI_API_URL` values fail before evaluation, and normalized `/v1` URLs produce the expected chat and embedding routes. Confirm FAQ/custom JSONL inputs still produce per-query logs, incrementally flushed JSONL, and the existing aggregate report format.
- Run Dart analysis, focused evaluator tests, CLI `--help`, and `git diff --check`; confirm no `lib/` files are modified and the removed macOS host is no longer documented or invoked.
- A live evaluation against the user’s endpoint is optional and requires its URL, deployed model IDs, and any needed API key; it is not required for offline automated tests.

# Delivery Steps

### ✓ Step 1: Add tool-local OpenAI-compatible model adapters
The evaluator can call Qwen chat and EmbeddingGemma embeddings through the shared endpoint without modifying app code.
- Add tool-local implementations of the existing `LocalLlmEngine` and `EmbeddingModel` contracts.
- Read the shared API base URI from `OPENAI_API_URL`, append `chat/completions` and `embeddings` to its `/v1` root, and send configured model IDs with optional `OPENAI_API_KEY` authentication.
- Preserve the EmbeddingGemma query prefix, canonical identity, 768-dimension validation, and current generation settings; treat `top_k`/`min_p` as documented endpoint extensions.
- Add mock-server tests for payloads, response parsing, errors, and timeouts.

### ✓ Step 2: Wire the CLI to endpoint inference
`tool/evaluation/evaluate_local_rag.dart` runs FAQ or JSONL evaluations through the existing gateway and local Zvec index, with no GGUF model loading or download.
- Read `OPENAI_API_URL` for the shared base URI and configure chat/embedding model IDs; keep `OPENAI_API_KEY` in the environment for optional authentication.
- Replace local model setup and remove evaluator-only model file requirements/downloads while preserving collection resolution and Zvec library bootstrap.
- Retain the three-minute per-query timeout, input/output logging, incremental JSONL, aggregate report, and continue-on-query-error behavior.
- Verify CLI parsing and existing evaluation/report behavior with focused tests and `--help`.

### ✓ Step 3: Remove the macOS app host and document terminal usage
The project no longer contains a Flutter macOS app runner for evaluation, while the direct terminal evaluator remains documented and usable on macOS.
- Remove `macos/`, `tool/evaluate_local_rag_host.dart`, and `tool/run_local_rag_macos.dart`.
- Update `tool/README.md` with direct CLI commands, `OPENAI_API_URL` base-URI setup, model IDs, authentication, and Zvec runtime requirements; remove GGUF-download and host-build instructions.
- Remove the obsolete macOS analyzer exclusion if applicable; retain dependencies still needed by mobile app targets.
- Run focused analysis/tests and confirm no `lib/` changes or stale host-launch references.

### ✓ Step 4: Move evaluation sources under `tool/evaluation/`
Evaluation implementation files live in a dedicated subfolder, while commands and tests continue to work from the repository root.
- Move the evaluator, OpenAI-compatible adapters, and evaluator support module into `tool/evaluation/`.
- Update test imports and README invocation paths without moving tests or changing generated report locations.
- Keep all changes outside `lib/`; run formatting, focused analysis/tests, CLI `--help`, and `git diff --check`.

### ✓ Step 5: Add Zvec retrieval-only evaluator and llama.cpp endpoint guidance
Provide a standalone retrieval evaluator that uses the existing Zvec search and the OpenAI-compatible embedding endpoint, without chat generation or app runtime changes.
- Add a CLI for labeled JSONL or exploratory FAQ queries, retrieval thresholds, per-query logs, incremental JSONL, and aggregate retrieval metrics.
- Reuse the evaluation runtime's project-root, collection-bundle, and Zvec native-library resolution.
- Verify llama.cpp chat sampler fields and embedding server requirements against its documentation; update adapter behavior, tests, and `tool/README.md` accordingly.
- Run focused tests, analysis, CLI help/configuration checks, and `git diff --check`; keep all changes outside `lib/`.