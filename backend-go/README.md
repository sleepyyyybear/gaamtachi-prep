# Gaâmtachi Advisor backend (Go · MySQL · Qdrant · Genkit)

Implements BACKEND_SPEC v3.3 / `openapi.yaml` 3.2.0, with two changes to the spec's §7–§8:

| Spec said | This code does |
|---|---|
| pgvector + Postgres full-text, fused in SQL | **Qdrant** collection with a dense and a sparse vector, fused with RRF inside Qdrant (one Query API call). MySQL keeps identity, sessions, consent, usage and the guideline text. |
| hand-rolled `openai-go` client | **Genkit** `googleai` and `openai` provider strategies, selected independently for rewrite, answer generation, embeddings and optional reranking; typed services call `ChatModel`, and the whole question is wrapped as one Genkit flow. |

Optional reranking is a prompt-based Genkit model operation after Qdrant combines dense and sparse
results with RRF; it does not replace retrieval or use a dedicated ranking API.

## What came from ai-chatbot, and what did not

| ai-chatbot | Here |
|---|---|
| `query_rewriter` (type + standalone + keyword query) | `advisor.Rewriter`, one cheap call, fail-soft. History is gone (one anonymous question), so it only distils keywords in both languages and tags a topic. |
| `retriever_vector` hybrid dense + BM25 | `search.Index.Search`: dense + sparse prefetch, RRF. Sparse vectors are built in Go (`internal/sparse`): accent-folded Vietnamese words + word pairs, hashed; Qdrant applies IDF. |
| `retriever_fuse` RRF | done by Qdrant |
| `reranker` | optional `llm.RerankService` prompt-based ranking, fail-soft to Qdrant's fused order |
| `generator` structured JSON + `[n]` citations | `llm.QueryService.Generate` → `{answer, used}`; citations are built from the **documents** of the passages used, not model text |
| `citation_grounding` lexical check | `advisor.Grounding`, a score logged per answer; enforced only if `GROUNDING_MIN_SCORE` > 0 |
| graph retrieval (Neo4j), decomposer, research loop, RMM memory, MCP/web lookup, multi-tenant docs, WebSocket streaming | **Left out on purpose.** The spec forbids storing anything about a question, the phone has no streaming, and an anonymous single question has no tenant or history. Each can be added later behind the same interfaces. |

## Streaming

`POST /v1/advisor/ask/stream` answers as server-sent events: `stage` events while the work runs (`understanding`, `searching`, `ranking`, `writing`, `checking`), then one `answer` or one `error`. Progress is streamed; the answer text is sent once, after the output guard accepted it, so the phone never shows text the guard would have rejected. `POST /v1/advisor/ask` stays for older apps. Behind a reverse proxy, turn off response buffering and compression for this route. Stages reach the pipeline through the request context; if Genkit does not pass context values into the flow function, stage events stop (answers still arrive), so check this on first run.

## Layout

```
cmd/advisor            serve | initdb | migrate | ingest <dir> | pubmed <dir>
internal/config        env → Config (+ validation)
internal/dbinit        creates the database and application account (stdlib only, unit-tested)
internal/auth          Google/Apple ID-token check (stdlib RS256 + JWKS cache), gs1. session tokens, subject HMAC
internal/store         MySQL: sessions, consent, usage cap, corpus catalog; goose migrations; initdb
internal/search        Qdrant hybrid index
internal/sparse        Vietnamese-aware sparse encoder
internal/llm           Genkit ChatModel and typed query, rewrite, embed and rerank services
internal/advisor       pipeline, prompts (embedded), output guard, grounding
internal/flows         Genkit flow around the pipeline
internal/httpapi       handlers, rate limits, static signed files
internal/corpus        guideline file parser, chunker, loader
internal/pubmed        PubMed (NCBI E-utilities) search + fetch → review files in the corpus format
```

## Run

After approving documents in `data-pipeline/data/curated`, run `gamatachi-pipeline seed-all` from
`data-pipeline/` to export them to `backend-go/corpus-markdown/`. The `make ingest` target loads that
generated corpus; it does not ingest review-draft data.

```
cp .env.example .env     # fill keys; IDENTITY_HMAC_KEY = openssl rand -base64 32
go mod tidy              # first time: resolves dependencies, writes go.sum
make up initdb migrate ingest run
```

The HTTP API listener is configured with `HTTP_HOST` and `HTTP_PORT`. The default host is blank
(listen on all interfaces) and the default port is `8080`; valid ports are `1`–`65535`. With Docker
Compose, `HTTP_PORT` is the port inside the container and `PORT` is the host port published by
Compose. Leave `HTTP_HOST` blank in the container so the published port can reach the API.

## Google AI Studio and model routing

The `.env.example` selects Gemini for query rewriting, answer generation, and embeddings. Create an
API key in [Google AI Studio](https://aistudio.google.com/app/apikey), copy `.env.example` to `.env`,
and set `GEMINI_API_KEY` there; do not commit the key. Example model IDs are
`googleai/gemini-flash-latest` for both prompt operations and
`googleai/gemini-embedding-001` for embeddings. The embedding model defaults to 3072 dimensions,
which must match `EMBED_DIM` and the selected Qdrant collection.

`REWRITE_PROVIDER`/`REWRITE_MODEL` and `GENERATE_PROVIDER`/`GENERATE_MODEL` are independent; their
temperature and token limits are controlled by the corresponding `*_TEMPERATURE` and
`*_MAX_TOKENS` settings. `EMBED_PROVIDER` selects the one embedding model shared by query and
passage vectors; `EMBED_QUERY_TASK_TYPE` and `EMBED_PASSAGE_TASK_TYPE` configure Gemini's retrieval
task roles. Provider values are `googleai` and `openai`. To keep using OpenRouter and NVIDIA,
select `openai` for the relevant operations and fill in the existing `CHAT_*` and `EMBED_*`
endpoint credentials. Unset selectors continue to use the OpenAI-compatible endpoints by default.

`BuildModels` registers the selected provider strategies and composes the named operation profiles.
`RewriteService`, `QueryService`, `EmbedService`, and the optional `RerankService` call `ChatModel`;
the advisor pipeline remains responsible for orchestration. Query and passage embeddings share one
configured embedding model and dimension so they remain comparable in Qdrant.

The example also enables the optional reranker with `RERANK_PROVIDER=googleai` and
`RERANK_MODEL=googleai/gemma-4-26b-a4b-it`; it uses the same `GEMINI_API_KEY`. Gemma is a general
instruction model used here by an application prompt to assess relevance, not Google's dedicated
Ranking API. Qdrant still performs dense+sparse retrieval and RRF first; the model only reorders the
retrieved candidates, and failures or invalid rankings keep the fused Qdrant order. Leave
`RERANK_PROVIDER` empty to disable model reranking.

`RERANK_MAX_CANDIDATES` bounds how many fused passages are sent to the model, while `RERANK_TOP_N`
limits how many ranked passages reach answer generation. `RERANK_TEMPERATURE` and
`RERANK_MAX_TOKENS` tune only the rerank call. An `openai` rerank profile uses the existing
`CHAT_BASE_URL` and `CHAT_API_KEY`; no reranker endpoint or separate key is used. The former
`RERANK_URL`, `RERANK_API_KEY`, and `RERANK_STYLE` HTTP settings are retired and are not compatible;
replace them with `RERANK_PROVIDER` and `RERANK_MODEL`. Model scores are heuristic, not calibrated
probabilities, so keep `RERANK_MIN_SCORE` unset unless it has been tuned for the selected model.

When changing the embedding provider, model, or dimension, follow the fresh-collection procedure
under [Rebuilding embeddings](#rebuilding-embeddings) before serving from the new index.

## Database (MySQL 8.0.16+)

`advisor initdb` is the first-time setup. It reads only `DATABASE_URL`, `DATABASE_ADMIN_URL` and `DATABASE_USER_HOST`, so it runs before any model or identity setting exists:

1. connects with the **admin** account (`DATABASE_ADMIN_URL`, for example root);
2. `CREATE DATABASE IF NOT EXISTS` for the name in `DATABASE_URL`, utf8mb4 / `utf8mb4_unicode_ci`;
3. creates the application account from `DATABASE_URL` (user, password, host from `DATABASE_USER_HOST`), sets its password, and grants `SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES` on that database only. Skipped when the application account is the admin account;
4. applies the goose migrations with the application account.

It is safe to run again. Names are validated before they go into a statement (MySQL takes no placeholders for identifiers) and the password is sent as an argument, never inside the SQL text or the logs. After that, `advisor migrate` (each deploy) applies new migrations and creates the Qdrant collection. Keep `DATABASE_ADMIN_URL` out of the running service's environment.

MySQL notes: all times are UTC (`time_zone` is set to `+00:00` on every connection); the monthly cap is one `INSERT ... ON DUPLICATE KEY UPDATE` whose `IF()` stops at the cap, and `RowsAffected` = 0 means the cap was reached (the DSN must keep `clientFoundRows` off, which `store.ParseDSN` forces); document titles compare exactly (`utf8mb4_bin`) so Vietnamese titles that differ only by a mark stay separate. `VALUES()` in the upserts also works on MariaDB 10.5+.

## PubMed integration (research abstracts for the Advisor)

`advisor pubmed <dir>` searches PubMed with a fixed list of queries, keeps suitable abstracts and writes one corpus file per article (`pmid-<PMID>.md`) plus `_review.csv` (every article seen, kept or left out, and why). It does **not** touch MySQL or Qdrant. The flow is:

```
export NCBI_EMAIL=you@example.org            # required: NCBI asks every tool to say who runs it
export NCBI_API_KEY=...                      # optional: 10 requests/s instead of 3
go run ./cmd/advisor pubmed ./corpus-pubmed  # 1. fetch
# 2. a clinician reads ./corpus-pubmed, deletes files that should not be used
go run ./cmd/advisor ingest ./corpus-pubmed  # 3. load what is left (same loader as guidelines)
```

Make shortcuts: `make pubmed`, then `make ingest-pubmed`.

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
4. **Freshness.** Re-run the export now and then into a fresh folder; articles retracted later are flagged by NCBI and filtered on the next run, but already-loaded ones need removing by hand (delete the document, re-ingest).
5. **Verified here:** the three query forms I tried were accepted by PubMed and returned results (32, 337 and 339 matches). The HTTP client was tested against a local fake server, not against NCBI (the sandbox cannot reach it), so run one export with a small `PUBMED_MAX_PER_QUERY=3` first.

## Starter knowledge (seed content)

`internal/seed/content/*.md` are short notes on PrEP/PEP in Vietnam (30 files: 29 Vietnamese and 1 English on the WHO lenacapavir guideline; PrEP and PEP, missed doses, testing, treatment and U=U, syphilis, gonorrhoea, chlamydia, hepatitis A, B and C, trichomonas, HPV, mpox, depression, doxy-PEP, mother-to-child, chemsex). They are compiled into the program (`go:embed`), so edit the files and rebuild. `internal/seed/SOURCES.md` lists where each came from and under what licence.

- `advisor initdb` loads them as its last step (embeds, creates the Qdrant collection, writes MySQL), **except in production**, where it skips unless `SEED_CONTENT=true`. If the model or Qdrant settings are missing it skips with a message.
- `advisor seed` (or `make seed`) runs the same load on its own. It is safe to repeat: unchanged files are skipped, a changed file replaces its old passages. Bump `version` (`seed-2`) when you change text so citations show it.
- They are **drafts written by the team, not clinically reviewed**; every file says so in its `source`. Have a clinician read them before `SEED_CONTENT=true` in production.
- Deliberately absent: drug interactions and side-effect management. Those need a clinician's wording.

### Rebuilding embeddings

Changing the embedding provider, model, or dimension requires a complete re-embedding into a fresh
`QDRANT_COLLECTION`; vectors from different embedding spaces must not share a collection. Create the
new collection and populate it before switching the serving backend to it:

```bash
QDRANT_COLLECTION=guidelines-gemini-v1 go run ./cmd/advisor migrate
QDRANT_COLLECTION=guidelines-gemini-v1 go run ./cmd/advisor ingest --force-reembed ./corpus-markdown
# Or rebuild the bundled seed corpus instead:
QDRANT_COLLECTION=guidelines-gemini-v1 go run ./cmd/advisor seed --force-reembed
```

Use the same new collection name for the complete ingest and the serving backend, and only switch
traffic after the re-embedding command succeeds. `--force-reembed` is also available for loading
unchanged documents into the active collection; normal ingest and seed runs continue to skip them.

**Check the notes without a database:** `make seed-check` (or `go run ./cmd/seedcheck`) pushes all notes through the real parser, chunker and checksum skip into memory and prints a report (notes, passages, second run loads 0). It needs no database, keys or network. It does not test real embeddings or the real search index; only `make seed` against your stack does.

## Web collection and triage

Web discovery, fetching, and triage are owned by the Python `data-pipeline` CLI. The Go backend
provides only the final corpus parser and rejects drafts with `license: REVIEW REQUIRED` or a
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
reviewer update the metadata and move the approved file into a corpus input directory. Do not point
`advisor ingest` at raw or review-draft directories. For medical journals, `advisor pubmed` remains
the separate review-first export.

**If a site blocks the crawler, do not work around it.** Do not hide its identity, rotate addresses,
or solve CAPTCHAs. Contact the site owner and request permission or a shareable feed; until then,
read pages manually and write original notes. Discovery and crawl are tested against local HTTP
servers only; check the output of a first small run before continuing.

## Book and source candidates

`docs/BOOK_CANDIDATES.md` tracks proposed Tier A/B sources, licences, permission state and
evidence. `corpus-books/SOURCES.md` records only cleared, converted and clinically reviewed books.
Raw books and generated book text are ignored by git and by `ingest`; only manifests and the ledger
are committed.

## Privacy rules kept in code

- Questions, passages, prompts and answers are never logged or stored; errors are logged by kind, never by text (tests assert this).
- Genkit traces hold prompts and answers. No exporter is configured, and `GENKIT_ENV=dev` is **refused** when `APP_ENV=production`.
- Only `sub` is read from identity tokens; stored identity is `HMAC(key, provider:sub)`; session tokens are stored as SHA-256 only.

## Testing the Go backend

Run the full test suite from `backend-go/` with Docker available:

```bash
make test
```

This runs `go vet` and the full Go test suite with the `integration` build tag. In addition to unit tests, Testcontainers starts disposable MySQL 8.4 and Qdrant containers for integration tests, then removes them when the tests finish. The integration tests cover MySQL migrations and persistence (including consent, erasure, usage refunds and the concurrent usage cap), Qdrant indexing and search, and the composed in-process HTTP advisor flow. Model requests go to a deterministic local OpenAI-compatible test server; no provider credentials or paid API calls are needed.
