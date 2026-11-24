# Gaâmtachi Advisor backend (Go · MySQL · Qdrant · Genkit)

Implements BACKEND_SPEC v3.3 / `openapi.yaml` 3.2.0, with two changes to the spec's §7–§8:

| Spec said | This code does |
|---|---|
| pgvector + Postgres full-text, fused in SQL | **Qdrant** collection with a dense and a sparse vector, fused with RRF inside Qdrant (one Query API call). MySQL keeps identity, sessions, consent, usage and the guideline text. |
| hand-rolled `openai-go` client | **Genkit** `compat_oai` plugin (OpenRouter, NVIDIA NIM or any OpenAI-compatible endpoint), `GenerateData` for typed JSON output, the whole question wrapped as one Genkit flow. |

Reranking stays plain HTTP (`internal/rerank`) because Genkit has no rerank action.

## What came from ai-chatbot, and what did not

| ai-chatbot | Here |
|---|---|
| `query_rewriter` (type + standalone + keyword query) | `advisor.Rewriter`, one cheap call, fail-soft. History is gone (one anonymous question), so it only distils keywords in both languages and tags a topic. |
| `retriever_vector` hybrid dense + BM25 | `search.Index.Search`: dense + sparse prefetch, RRF. Sparse vectors are built in Go (`internal/sparse`): accent-folded Vietnamese words + word pairs, hashed; Qdrant applies IDF. |
| `retriever_fuse` RRF | done by Qdrant |
| `reranker` | `internal/rerank` (nvidia / cohere shapes), fail-soft |
| `generator` structured JSON + `[n]` citations | `llm.Models.Generate` → `{answer, used}`; citations are built from the **documents** of the passages used, not model text |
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
internal/rerank        HTTP reranker
internal/llm           Genkit models: chat, rewrite, embeddings
internal/advisor       pipeline, prompts (embedded), output guard, grounding
internal/flows         Genkit flow around the pipeline
internal/httpapi       handlers, rate limits, static signed files
internal/corpus        guideline file parser, chunker, loader
internal/pubmed        PubMed (NCBI E-utilities) search + fetch → review files in the corpus format
```

## Run

```
cp .env.example .env     # fill keys; IDENTITY_HMAC_KEY = openssl rand -base64 32
go mod tidy              # first time: resolves dependencies, writes go.sum
make up initdb migrate ingest run
```

## Database (MySQL 8.0.16+)

`advisor initdb` is the first-time setup. It reads only `DATABASE_URL`, `DATABASE_ADMIN_URL` and `DATABASE_USER_HOST`, so it runs before any model or identity setting exists:

1. connects with the **admin** account (`DATABASE_ADMIN_URL`, for example root);
2. `CREATE DATABASE IF NOT EXISTS` for the name in `DATABASE_URL`, utf8mb4 / `utf8mb4_unicode_ci`;
3. creates the application account from `DATABASE_URL` (user, password, host from `DATABASE_USER_HOST`), sets its password, and grants `SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, DROP, INDEX, REFERENCES` on that database only. Skipped when the application account is the admin account;
4. applies the goose migrations with the application account.

It is safe to run again. Names are validated before they go into a statement (MySQL takes no placeholders for identifiers) and the password is sent as an argument, never inside the SQL text or the logs. After that, `advisor migrate` (each deploy) applies new migrations and creates the Qdrant collection. Keep `DATABASE_ADMIN_URL` out of the running service's environment.

MySQL notes: all times are UTC (`time_zone` is set to `+00:00` on every connection); the monthly cap is one `INSERT ... ON DUPLICATE KEY UPDATE` whose `IF()` stops at the cap, and `RowsAffected` = 0 means the cap was reached (the DSN must keep `clientFoundRows` off, which `store.ParseDSN` forces); document titles compare exactly (`utf8mb4_bin`) so Vietnamese titles that differ only by a mark stay separate. `VALUES()` in the upserts also works on MariaDB 10.5+.

`corpus-sample/` is a placeholder, not clinical content. Real guideline files need clinical review (OPEN-6).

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

**Check the notes without a database:** `make seed-check` (or `go run ./cmd/seedcheck`) pushes all notes through the real parser, chunker and checksum skip into memory and prints a report (notes, passages, second run loads 0). It needs no database, keys or network. It does not test real embeddings or the real search index; only `make seed` against your stack does.

## Collecting source pages (crawl)

`advisor crawl <urls-file> <dir>` (or `make crawl CONTACT=you@example.org`) saves the readable text of the pages listed in `corpus-sample/crawl-urls.txt` as `.raw` files. It follows no links and only fetches hosts on an allow list: the private hospital libraries (Tâm Anh, Vinmec, Hoàn Mỹ), Bệnh viện Nhân dân 115, the Hospital for Tropical Diseases, the legal-text sites, and the public hospitals Bạch Mai, Chợ Rẫy, Nhi Đồng 1, Từ Dũ and Nhi Trung ương. The public-hospital addresses are from general knowledge and unchecked; add others with `CRAWL_ALLOW_HOSTS`.

It keeps to medical and health-education content: pages that look like hospital or community news (events, ceremonies, openings, partnerships, charity, conferences, promotions, recruitment, price lists) are skipped, judged by the address and the title only, so a disease article filed under a "news" section is still kept. **Large sites (thousands of articles):** `make discover SITE=https://vinmec.com CONTACT=you@example.org` reads the site's `robots.txt` and the sitemaps it names, and writes the page addresses (not their text) to `corpus-sample/discovered-urls.txt`, up to `CRAWL_MAX_URLS`. Read and trim that list, then `advisor crawl` it; pages already saved in the output folder are skipped, so a long run can be stopped and resumed. It uses the same delay, jitter, robots rules and news filter, and visits only listed hosts. Thousands of raw pages cannot be reviewed by hand: take a topic at a time, and only rewritten, clinician-reviewed notes go into the Advisor (the raw files never do).

Title words are matched as whole words (so "lễ" does not hit inside another word), grouped by kind (ceremonies, openings, partnerships, awards, charity, visits, conferences, promotions, recruitment, press, English) in `internal/webcrawl/crawl.go`. Known limits: title and address only, no Unicode NFC/NFD normalisation, and a rare medical title with a marker word can be skipped. Add your own marker words with `CRAWL_SKIP_WORDS`. For medical journals, `advisor pubmed` already exports PubMed abstracts for review.

It is polite on purpose: it obeys `robots.txt`; it tells site owners who you are (`CRAWL_CONTACT`); it waits `CRAWL_DELAY` (default 3s) **plus a random jitter** of up to `CRAWL_JITTER` (default the same 3s) between requests to a site, so requests are spread out; it waits for `Retry-After` when a site says 429 or 503; and it stops asking a site that answers 403 or 429 twice.

**If a site blocks the crawler, do not work around it.** The crawler does not hide its identity, rotate addresses or solve CAPTCHAs, and it should not be changed to. A block means the owner does not want automated access. Email the hospital's communications or IT office, say who you are (a non-profit PrEP-adherence app) and what you want to use, and ask for permission or for the content in a form they can share (a sitemap, an RSS feed, a data export, or the right to quote with credit). Until then, read the pages by hand and write your own notes.

The `.raw` files are **raw material, not seed content**: the pages belong to their publishers, and `ingest` and the seed loader never read `.raw`. Read each one, write a short note in your own words into `internal/seed/content/` (with the link and date in `source`), add a line to `internal/seed/SOURCES.md`, and have a clinician review it. This was written and tested against a local test server only; the sandbox could not reach the real sites, so check the output of a first small run.

## Book and source candidates

`docs/BOOK_CANDIDATES.md` tracks proposed Tier A/B sources, licences, permission state and
evidence. `corpus-books/SOURCES.md` records only cleared, converted and clinically reviewed books.
Raw books and generated book text are ignored by git and by `ingest`; only manifests and the ledger
are committed.

## Privacy rules kept in code

- Questions, passages, prompts and answers are never logged or stored; errors are logged by kind, never by text (tests assert this).
- Genkit traces hold prompts and answers. No exporter is configured, and `GENKIT_ENV=dev` is **refused** when `APP_ENV=production`.
- Only `sub` is read from identity tokens; stored identity is `HMAC(key, provider:sub)`; session tokens are stored as SHA-256 only.

## Verification status — read this

**Compiled and tested here (stdlib only, Go 1.24):** `sparse`, `auth`, `config` (vet only), `advisor`, `httpapi`, `rerank`, `corpus`, `pubmed`, `seed`. Those tests cover the spec's §5.5 and §9.4 lists that do not need a database: verification cases, nonce rules, refund-on-failure, cap, consent/erase semantics, guard rules, no-evidence 422, retry-then-500, log-leak checks.

**Written but never compiled:** the `pubmed`, `seed` and initdb-seed code in `cmd/advisor`, `store` (MySQL, now with `go-sql-driver/mysql`), `search`, `llm`, `flows`, `cmd/advisor`. The Go module proxy is unreachable from the build sandbox and Genkit/Qdrant need Go 1.25 (sandbox has 1.24). I read both libraries' source to write them, but expect a few compile errors on the first `go build`. Things to check first:

1. `ai.WithConfig(map[string]any{...})` accepted by the SDK-config model (`temperature`, `max_tokens`).
2. Embedder `Options` as a map (`dimensions`, `extra.input_type`, `extra.truncate`).
3. Resolution of model names with a slash (`chat/vendor/model`) through `OpenAICompatible.ResolveAction`.
4. Qdrant: `Modifier_Idf.Enum()`, `NewPointsSelectorFilter`, and that a keyword payload index on `language`/`document_id` is created.
5. SQL in `store` and `store.InitDatabase` (usage upsert with `IF(question_count < cap, ...)` read through `RowsAffected`, consent upsert, `CREATE USER ... IDENTIFIED BY ?` over `interpolateParams`), best run against a real MySQL 8.4 with the spec's parallel-request test (20 requests at count 29 → one success). The `dbinit` package (statement plan, name validation, password kept out of SQL) is stdlib-only and its tests pass.

**Not built yet:** `/metrics`, a MySQL/Qdrant integration test suite, the Google/Apple end-to-end test with real tokens, and the daily job beyond `Cleanup`.
