# Gaâmtachi Advisor backend (Go · MySQL/Firestore · Qdrant · Genkit)

Implements BACKEND_SPEC v3.3 / `openapi.yaml` 3.2.0, with two changes to the spec's §7–§8:

| Spec said | This code does |
|---|---|
| pgvector + Postgres full-text, fused in SQL | **Qdrant** collection with a dense and a sparse vector, fused with RRF inside Qdrant (one Query API call). The Go API stores runtime account data in the selected MySQL or Firestore backend; MySQL keeps the guideline text. |
| hand-rolled `openai-go` client | **Genkit** `googleai` and `openai` provider strategies for rewrite, answer generation, and embeddings; direct Google Decisions API adapters handle optional reranking and optional front-door classification. The whole medical question pipeline is wrapped as one Genkit flow. |

Optional reranking uses Google Gemini Decision 1 after Qdrant combines dense and sparse results
with RRF; it does not replace retrieval.

## What came from ai-chatbot, and what did not

| ai-chatbot | Here |
|---|---|
| `query_rewriter` (type + standalone + keyword query) | `advisor.Rewriter`, one cheap call, fail-soft. It uses relevant prior person questions to clarify follow-ups, then distils keywords in both languages and tags a topic. |
| `retriever_vector` hybrid dense + BM25 | `search.Index.Search`: dense + sparse prefetch, RRF. Sparse vectors are built in Go (`internal/sparse`): accent-folded Vietnamese words + word pairs, hashed; Qdrant applies IDF. |
| `retriever_fuse` RRF | done by Qdrant |
| `reranker` | optional direct Google Gemini Decision 1 ranking, fail-soft to Qdrant's fused order |
| `generator` structured JSON + `[n]` citations | `llm.QueryService.Generate` → `{answer, used}`; citations are built from the **documents** of the passages used, not model text |
| `citation_grounding` lexical check | `advisor.Grounding`, a score logged per answer; enforced only if `GROUNDING_MIN_SCORE` > 0 |
| graph retrieval (Neo4j), decomposer, research loop, RMM memory, MCP/web lookup, multi-tenant docs, WebSocket streaming | **Left out on purpose.** The spec forbids persisting question data, and requests have no tenant-scoped retrieval. Recent conversation context is supplied by the client per request rather than stored as server-side memory. Each can be added later behind the same interfaces. |

## Conversation context

The Flutter client can send up to five recent completed Q&A turns alongside the current question in the `conversation` array; each turn has `question` and `answer` fields. The client redacts supported personal identifiers from these messages before sending them. The backend treats conversation text as untrusted context: relevant earlier person questions may clarify a follow-up during rewriting, retrieval, and answer generation, while advisor replies are not clinical evidence. The context is request-scoped and is not retained as server-side conversation memory.

## Streaming

`POST /v1/advisor/ask/stream` returns one `answer` or one `error` server-sent event. Its answer data uses the same `route`, `topic`, `answer`, and `citations` contract as the JSON endpoint; successful `route=answer` replies also include `usage: {remaining, total}` from the account store. Fixed templates and navigation routes bypass generation and omit usage. Medical answer text is sent once after the output guard accepts it. `POST /v1/advisor/ask` stays for older apps. Behind a reverse proxy, turn off response buffering and compression for this route; the client handles its loading animation locally.

Transient model-call availability failures (`UNAVAILABLE`, `RESOURCE_EXHAUSTED`, HTTP `429`, and HTTP `5xx`) get up to two retries per advisor request, with capped exponential backoff and jitter; structured-output parsing and other permanent errors are not retried. Exhaustion returns HTTP `503` (or an SSE `error` event with `status:503`), refunds usage, and lets the app tell the person the AI provider is temporarily unavailable.

## Front-door Advisor routing

The optional Decision 1 intent router is separate from the retrieval reranker. The backend keeps it
disabled unless `ADVISOR_ROUTER_PROVIDER=google_decisions` and
`ADVISOR_ROUTER_MODEL=gemini-decision-1` are set; it reuses `GEMINI_API_KEY`. Build the Flutter app
with `--dart-define=ADVISOR_ROUTER_ENABLED=true` only when the backend is enabled and the updated
consent disclosure has been reviewed. The Flutter flag defaults to false; Advisor crisis questions
still reach the gateway, where a deterministic urgent-question check runs before answer generation.

When cloud routing is enabled, eligible consented online requests classify the redacted question
into greeting, casual chat, profanity, prompt attack, suicidal intent, app help, or medical before
monthly usage accounting. Greeting/chat/boundary cases return fixed localized text
(`route=template`); app help opens the existing FAQ (`route=faq`); suicidal intent opens Help
(`route=help`, `topic=crisis`).
These nonmedical routes do not invoke retrieval or answer generation and do not consume monthly
Advisor usage. Only medical requests return `route=answer` and use the existing pipeline. Per-IP and
per-user request throttles still apply to every category. Decision 1 may incur Google provider usage
or cost even when no answer-generation call or monthly Advisor usage occurs. The redacted question,
including potentially sensitive or crisis content, is sent to Google for classification; review
applicable privacy and data-handling requirements before enabling cloud routing. Errors, policy
blocks, and invalid categories fail closed with a retryable service error and do not consume monthly
usage.

## Layout

```
cmd/advisor            serve | pubmed <dir>
internal/accountstore  runtime account contracts and backend factory
internal/config        env → Config (+ validation)
internal/auth          Google/Apple ID-token check (stdlib RS256 + JWKS cache), gs1. session tokens, subject HMAC
internal/store         MySQL runtime account adapter
internal/firestore     Firestore runtime account adapter
internal/search        Qdrant hybrid-search reads
internal/sparse        Vietnamese-aware sparse encoder
internal/llm           Genkit ChatModel, Decision 1 classifier and reranker, query/rewrite/embed services
internal/advisor       pipeline, classification contract, prompts (embedded), output guard, grounding
internal/flows         Genkit flow around the pipeline
internal/httpapi       handlers, rate limits, static signed files
internal/corpus        legacy Go parser/chunker compatibility tests
internal/pubmed        PubMed (NCBI E-utilities) search + fetch → review files in the corpus format
```

## Run

The Go advisor consumes the index created by the Python `backend-sync` job. Compose runs that
one-shot job before the API; rerun it explicitly after changing the curated corpus or backend
configuration. `backend-sync` remains MySQL-based regardless of the Go API's `ACCOUNT_STORE`.

```
cp .env.example .env     # fill keys; IDENTITY_HMAC_KEY = openssl rand -base64 32
make -C .. up            # starts MySQL/Qdrant, syncs the backend, then starts the API
```

`ACCOUNT_STORE` defaults to `mysql`. For Firestore, set `ACCOUNT_STORE=firestore` and
`FIRESTORE_PROJECT_ID`; this changes only the Go API's runtime account/session store. Compose still
starts MySQL because the separate `backend-sync` job uses it for schema and corpus synchronization.

The HTTP API listener is configured with `HTTP_HOST` and `HTTP_PORT`. The default host is blank
(listen on all interfaces) and the default port is `8080`; valid ports are `1`–`65535`. With Docker
Compose, `HTTP_PORT` is the port inside the container and `PORT` is the host port published by
Compose. Leave `HTTP_HOST` blank in the container so the published port can reach the API.

## Google AI Studio and model routing

The `.env.example` selects Gemini for query rewriting, answer generation, and embeddings. Create an
API key in [Google AI Studio](https://aistudio.google.com/app/apikey), copy `.env.example` to `.env`,
and set `GEMINI_API_KEY` there; do not commit the key. Example model IDs are
`googleai/gemini-flash-latest` for query rewriting, `googleai/gemini-3.5-flash-lite` for answer
generation, and `googleai/gemini-embedding-001` for embeddings. The embedding model defaults to 1536
dimensions, which must match `EMBED_DIM` and the selected Qdrant collection.

`REWRITE_PROVIDER`/`REWRITE_MODEL` and `GENERATE_PROVIDER`/`GENERATE_MODEL` are independent; their
temperature and token limits are controlled by the corresponding `*_TEMPERATURE` and
`*_MAX_TOKENS` settings. `REWRITE_THINKING_LEVEL` and `GENERATE_THINKING_LEVEL` independently select
Gemini's thinking level (`minimal`, `low`, `medium`, or `high`; both default to `medium`). For
`gemini-3.5-flash-lite`, the configured level is sent while temperature, top-p, and top-k remain
unset as required by the model; other models retain their provider settings.
`EMBED_PROVIDER` selects the one embedding model shared by query and passage vectors; `EMBED_QUERY_TASK_TYPE` and
`EMBED_PASSAGE_TASK_TYPE` configure Gemini's retrieval task roles. Provider values are `googleai`
and `openai`. To keep using OpenRouter and NVIDIA,
select `openai` for the relevant operations and fill in the existing `CHAT_*` and `EMBED_*`
endpoint credentials. Unset selectors continue to use the OpenAI-compatible endpoints by default.

`BuildModels` registers the selected provider strategies and composes the named operation profiles.
`RewriteService`, `QueryService`, and `EmbedService` use `ChatModel`; the optional Decision 1
reranker calls Google's Decisions REST API directly. The advisor pipeline remains responsible for
orchestration. Query and passage embeddings share one configured embedding model and dimension so
they remain comparable in Qdrant.

Reranking is disabled by default. To opt in, set `RERANK_PROVIDER=google_decisions` and
`RERANK_MODEL=gemini-decision-1`; this direct Google Gemini Decisions API call uses
`GEMINI_API_KEY` and the existing `RERANK_MAX_CANDIDATES` limit. `RERANK_TOP_N` controls how many
selected passages reach answer generation. Qdrant still performs dense+sparse retrieval and RRF
first; Decision 1 sends one choice question over the bounded fused candidate pool, using opaque
labels to map probabilities back to candidates. Probabilities are relative to that candidate set,
and equal scores retain fused input order.

The Decisions request has a separate two-second deadline. API failures, policy blocks, timeouts, or
invalid/incomplete responses fail reranking only; the answer pipeline keeps the fused Qdrant order.
Question and passage contents are sent to Google, so confirm the applicable medical-data and vendor
approval requirements before enabling it in production. Keep `RERANK_MIN_SCORE` unset unless its
probability threshold has been calibrated for the selected model and candidate pool.

For temporary generation troubleshooting, set `ADVISOR_LOG_RAW_MODEL_OUTPUT=true`. On generation
failures, the backend may log up to 16 KiB of the provider's raw HTTP response; when structured
output decoding fails after a response is available, it also logs the generated text (up to 16 KiB)
and safe parser metadata. The response can include health or personal information, so keep this
disabled by default, restrict log access and retention, and turn it off after collecting the needed
diagnostic. The code default is disabled; `runtime.env.yaml` currently enables the flag temporarily
for this troubleshooting pass.

RAG-Fusion is the required retrieval path: the Advisor always attempts query rewriting for in-scope
questions, searches the original question as an independent anchor alongside validated variants,
and fuses successful result lists with weighted reciprocal-rank fusion before optional reranking.
If rewriting fails or returns invalid output, the original question remains the runtime fallback;
there is no configurable single-query retrieval mode.

While waiting, the Advisor shows a generic localized loading label with punctuation animated
locally. It does not make a progress-only model call or stream backend progress details; answer and
error delivery and request cancellation remain unchanged.

When changing the embedding provider, model, or dimension, follow the fresh-collection procedure
under [Rebuilding embeddings](#rebuilding-embeddings) before serving from the new index.

## Runtime account store

Each Go API process initializes exactly one account store, selected at startup by `ACCOUNT_STORE`:
`mysql` (the default) or `firestore`. `httpapi` uses a provider-neutral account interface; readiness,
daily cleanup, and shutdown are performed through the selected runtime-store implementation. The
unselected account backend is not initialized.

### MySQL

When `ACCOUNT_STORE=mysql`, set `DATABASE_URL` to a MySQL 8.0.16+ Go driver DSN. It is required only
for this selection. The Go adapter preserves existing session, consent, monthly usage, and erasure
behavior and does not change the MySQL schema.

### Firestore

When `ACCOUNT_STORE=firestore`, set `FIRESTORE_PROJECT_ID`; `FIRESTORE_DATABASE_ID` is optional and
defaults to Firestore's `(default)` database. The official Go client uses server-side Application
Default Credentials (ADC), including workload identity or the attached service account on a managed
runtime. Grant that runtime identity only the required Firestore data access (for example,
`roles/datastore.user`) and avoid service-account key files in images or deployments. For local
non-emulator runs, ADC can be initialized with `gcloud auth application-default login`.

The adapter stores keyed subject/token hashes and only the account consent, session provider/expiry/
revocation, and per-UTC-month usage metadata. It does not persist raw identity tokens or Advisor
questions/answers. Firestore is server-side only; no Firestore credentials or account data are added
to Flutter.

For local emulator use, start the Firestore emulator separately:

```bash
gcloud emulators firestore start --project=demo-advisor --host-port=0.0.0.0:8080
```

Set `ACCOUNT_STORE=firestore`, `FIRESTORE_PROJECT_ID=demo-advisor`, and
`FIRESTORE_EMULATOR_HOST=host.docker.internal:8080` for the Go API in Docker Desktop. When running
the Go API directly on the host, use `localhost:8080` instead. The standard emulator environment
variable makes the client use the emulator without production credentials.

Switching `ACCOUNT_STORE` is **not a migration**: MySQL and Firestore hold separate account state,
with no dual writes or automatic backfill. Existing sessions, consent, and usage stay in the prior
store and will not be visible after switching. MySQL remains required by the Python `backend-sync`
workflow for corpus schema and synchronization; this option does not move that workflow or the
corpus catalog to Firestore.

## Backend-sync database (MySQL 8.0.16+)

The Python `backend-sync` one-shot service owns database/account provisioning, Alembic migrations,
corpus writes, and Qdrant collection setup. `make up` runs it before the Go API. Rerun it from
`backend-go/` with:

```bash
docker compose --env-file .env -f ../docker-compose.yml run --build --rm \
  backend-sync backend-sync --input-dir /data/curated
```

For operator runs outside Compose, use
`data-pipeline/run-backend-sync.sh` with host-reachable database and Qdrant endpoints in
the environment or an env file.

Fresh databases are provisioned with the admin account, then the app-scoped account receives only
the required database grants. Existing Goose v3 databases are schema-validated before Alembic
adoption; mismatched or partially initialized databases fail closed without dropping data. The
service is repeatable: unchanged corpus checksums are skipped and changed documents replace their
prior chunks and points. Keep `DATABASE_ADMIN_URL` out of the Go API service environment; only the
one-shot sync job receives it. In production, `SEED_CONTENT` must be explicitly enabled after
clinical review.

MySQL notes: all times are UTC (`time_zone` is set to `+00:00` on every connection); the monthly cap is one `INSERT ... ON DUPLICATE KEY UPDATE` whose `IF()` stops at the cap, and `RowsAffected` = 0 means the cap was reached (the DSN must keep `clientFoundRows` off, which `store.ParseDSN` forces); document titles compare exactly (`utf8mb4_bin`) so Vietnamese titles that differ only by a mark stay separate. `VALUES()` in the upserts also works on MariaDB 10.5+.

## PubMed integration (research abstracts for the Advisor)

`advisor pubmed <dir>` searches PubMed with a fixed list of queries, keeps suitable abstracts and writes one corpus file per article (`pmid-<PMID>.md`) plus `_review.csv` (every article seen, kept or left out, and why). It does **not** touch MySQL or Qdrant. The flow is:

```
export NCBI_EMAIL=you@example.org            # required: NCBI asks every tool to say who runs it
export NCBI_API_KEY=...                      # optional: 10 requests/s instead of 3
go run ./cmd/advisor pubmed ./corpus-pubmed  # 1. fetch
# 2. a clinician reads ./corpus-pubmed, deletes files that should not be used
# 3. copy approved files into ../data-pipeline/data/curated, then run:
docker compose --env-file .env -f ../docker-compose.yml run --build --rm \
  backend-sync backend-sync --input-dir /data/curated
```

`make -C .. pubmed` is a shortcut for the review-first export. The Go command never writes the live corpus.

**Rules built in**
- **Offline only.** Nothing is looked up while a question is answered, and a user's question is never sent to NCBI. The queries are fixed text (`DefaultQueries`, or your own file in `PUBMED_QUERIES_FILE`, one per line). This keeps the spec's promise that nothing about a question leaves the service.
- **Human review before the index.** PubMed holds studies, not Vietnamese national guidance. An abstract can be old, small, or about another population. Review is OPEN-6 work; the export never loads anything by itself.
- **Filters.** Kept: English, since `PUBMED_MIN_YEAR` (default 2015), a real abstract (300+ characters), and at least one of: Practice Guideline, Guideline, Systematic Review, Meta-Analysis, Randomized Controlled Trial, Review. Left out: retracted papers (publication type, "Retracted:" title, or a `RetractionIn` link), letters, comments, editorials, case reports, preprints.
- **Labelled as research.** Titles start with `PubMed:` and the version is `PMID n, year`. The model sees only the title as the passage label and the app shows title and version as the citation, so a study is never presented as a guideline. The `source` header says "research abstract, not a guideline; needs clinical review".
- **Polite client.** Identifies itself (tool + email), paces requests (350 ms, 110 ms with a key), retries 429/5xx up to three times, caps responses at 25 MB, accepts only numeric PMIDs, and never puts the API key in an error message.

**Settings** (read by this command only): `NCBI_EMAIL` (required), `NCBI_API_KEY`, `PUBMED_QUERIES_FILE`, `PUBMED_MAX_PER_QUERY` (1–200, default 20), `PUBMED_MIN_YEAR`, `PUBMED_BASE_URL`, `PUBMED_CACHE` (default `on`), `PUBMED_CACHE_DIR` (default `./corpus-pubmed-cache`), `PUBMED_SEARCH_CACHE_TTL` (default `24h`), `PUBMED_ARTICLE_CACHE_TTL` (default `168h`), `PUBMED_CACHE_ONLY` (default `false`).

- **Disk cache.** Searches and fetched articles are saved under `corpus-pubmed-cache/` so repeated exports do not flood NCBI and runs survive NCBI outages. Search results are fresh for 24h, articles for 168h (stale entries are refreshed when possible, falling back to cached text if NCBI is unavailable). Cached operational data is never ingested into the Advisor and never committed.

**Open points for the team**
1. **System prompt.** It says "use only the passages" and does not say what to do when a study and a guideline disagree. Adding "if a guideline passage and a `PubMed:` passage disagree, follow the guideline" is a clinical-safety change, so it is not made here; it needs review (OPEN-6). Until then, keep guideline files in the corpus and treat PubMed as support.
2. **Copyright.** Abstracts belong to their publishers. They are indexed for retrieval and paraphrased in answers; the app shows only title, PMID and year. Ask counsel if you plan to show or redistribute abstract text.
3. **Language.** Passages are English; the Advisor answers in the asker's language (the model translates). Check Vietnamese answers built from English abstracts with a clinician.
4. **Freshness.** Re-run the export now and then into a fresh folder; articles retracted later are flagged by NCBI and filtered on the next run, but already-loaded ones need removing from the curated corpus and cleaning up through the Python backend sync process.
5. **Verified here:** the three query forms I tried were accepted by PubMed and returned results (32, 337 and 339 matches). The HTTP client was tested against a local fake server, not against NCBI (the sandbox cannot reach it), so run one export with a small `PUBMED_MAX_PER_QUERY=3` first.

## Curated corpus

`data-pipeline/data/curated/` is the live backend corpus source. The Python backend-sync job reads
approved `.md` and `.txt` files from that directory; `gamatachi-pipeline seed-all` remains a
preparation/export workflow for the legacy backend Markdown and mobile outputs, not the live MySQL
or Qdrant writer. Keep review drafts, raw crawl output, and unapproved sources out of the curated
directory. Production corpus sync is skipped by default; set `SEED_CONTENT=true` only after
clinical review.

New or updated live content must be maintained under the Python curated corpus and synchronized
through the dedicated Docker image.

### Rebuilding embeddings

Changing the embedding provider, model, or dimension requires a complete re-embedding into a fresh
`QDRANT_COLLECTION`; vectors from different embedding spaces must not share a collection. Create the
new collection and populate it before switching the serving backend to it:

```bash
QDRANT_COLLECTION=knowledge_base-gemini-v1 docker compose --env-file .env -f ../docker-compose.yml run --build --rm \
  backend-sync backend-sync --input-dir /data/curated --force-reembed
```

The Compose one-shot service creates the new collection, synchronizes all curated documents, and
leaves the old collection untouched. Use the same new collection name for the serving backend and
only switch traffic after the sync succeeds. `--force-reembed` refreshes unchanged documents;
normal runs skip documents whose checksums have not changed.

## Web collection and triage

Web discovery, fetching, triage, corpus parsing, and live synchronization are owned by the Python
`data-pipeline` CLI. The backend-sync parser rejects drafts with `license: REVIEW REQUIRED` or a
non-cleared `permission_status`.

Run the staged workflow from `data-pipeline/` after activating the local Conda environment:

```bash
conda activate gamatachi-data-pipeline-intel
export CRAWL_CONTACT=you@example.org
gamatachi-pipeline discover https://vinmec.com --out-file data/review-input/vinmec.txt
# Read and manually trim the URL list before fetching anything
gamatachi-pipeline crawl --seed-file data/review-input/vinmec.txt --out-dir data/raw/web
gamatachi-pipeline triage --input-dir data/raw/web --out-dir data/review-drafts
```

Discovery and crawl share the curated host allow-list, `robots.txt` rules, contact-identifying
User-Agent, per-host pacing and jitter, bounded responses, `Retry-After` handling, and refusal
stops. Crawl fetches only the reviewed URL list, follows no page links, and writes quarantined
Markdown `.raw` files. Triage reads those files (and legacy JSON `.raw` files) and writes candidate
Markdown only to a separate review-draft directory; it never sends drafts to a distributor.

`REVIEW REQUIRED` and `permission_status: pending` drafts are not corpus content. A permissions
owner must verify reuse terms and evidence, and a clinician must review the content. Only then may a
reviewer update the metadata and move the approved file into `data-pipeline/data/curated/`. Never
mount raw or review-draft directories as the backend-sync corpus input. For medical journals,
`advisor pubmed` remains the separate review-first export.

**If a site blocks the crawler, do not work around it.** Do not hide its identity, rotate addresses,
or solve CAPTCHAs. Contact the site owner and request permission or a shareable feed; until then,
read pages manually and write original notes. Discovery and crawl are tested against local HTTP
servers only; check the output of a first small run before continuing.

## Book and source candidates

`docs/BOOK_CANDIDATES.md` tracks proposed Tier A/B sources, licences, permission state and
evidence. `corpus-books/SOURCES.md` records only cleared, converted and clinically reviewed books.
Raw books and generated book text are ignored by git and are not live backend corpus input until
they are approved and copied into the Python curated directory; only manifests and the ledger are
committed.

## Privacy rules kept in code

- Questions, passages, prompts and answers are never logged or stored; errors and recovered panics never include their raw text or value. Failure logs include the action, safe error type/class and, where available, allowlisted network/syscall metadata, plus the logging-site stack trace (tests assert sensitive text stays out).
- HTTP completion logs include a generated request ID, method, route template, status, and duration; Advisor stage completion logs share that ID and include success/error status and duration without user content.
- Genkit traces hold prompts and answers. No exporter is configured, and `GENKIT_ENV=dev` is **refused** when `APP_ENV=production`.
- Only `sub` is read from identity tokens; stored identity is `HMAC(key, provider:sub)`; session tokens are stored as SHA-256 only.

## Retrieval evaluation

`cmd/retrieval-eval` runs the required RAG-Fusion pipeline against the synthetic bilingual cases
in `internal/advisor/testdata/retrieval_eval.json`. It captures the selected passage IDs with a
local no-network generator and prints aggregate Recall@6, MRR@6, and p95 latency by language and
question category; it does not print case text or passage content. The dataset labels point to
stable IDs generated from the curated corpus, so update the labels if those source passages change.

Run from `backend-go/` with an initialized current Qdrant collection and the model settings from
your local environment. The default split is the held-out portion; reranking is controlled for each
run so the baseline can be compared both ways:

```bash
set -a
. ../.env
set +a
go run ./cmd/retrieval-eval -split holdout -reranker=off
go run ./cmd/retrieval-eval -split holdout -reranker=on
```

`-reranker=off` clears the reranker settings; `-reranker=on` selects Decision 1 and requires
`GEMINI_API_KEY`. `RETRIEVE_K` must be at least 6. The JSON report identifies `rag_fusion` as its
retrieval mode and reports `reranker_mode` as `off` or `google_decisions`. Use `-split all` for
development diagnostics. This synthetic dataset is a smoke comparison, not a quality evaluation;
production decisions require clinician-reviewed bilingual cases plus rerank latency, error/block
rate, and cost measurements. Off-topic cases have no relevant passage IDs and are excluded from
Recall@6 and MRR@6 averages, but remain included in case counts and latency percentiles.

## Testing the Go backend

Run the full test suite from `backend-go/` with Docker available:

```bash
make -C .. test
```

This runs `go vet` and the full Go test suite with the `integration` build tag. Testcontainers starts disposable MySQL 8.4, Qdrant, and Firestore emulator containers; Python/Alembic setup helpers prepare the MySQL schema and the stack test loads its fixture through Python backend sync before exercising the Go reader. The tests cover runtime persistence and factory selection (consent, erasure, usage refunds and concurrent caps), Firestore sessions/UTC usage/erasure/cleanup, Qdrant search, and the composed in-process HTTP advisor flow. Model requests go to a deterministic local OpenAI-compatible test server; no provider credentials or paid API calls are needed. The tagged suite also requires `uv`.
