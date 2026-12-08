# Gaâmtachi — Sources and Crawler Design Specification

Nov 22, 2026 · implementation spec for the coding agent

This document supplements `Gaâmtachi — Revised Architecture & Product Specification.md`. It is the
source of truth for how medical source material enters the Advisor corpus, how `doc_type` changes
retrieval, and how the crawler and triage tools must behave.

The implementation must preserve these constraints:

- The project is non-commercial.
- Raw crawled pages and unlicensed book text are never ingested.
- No crawler may hide its identity, rotate addresses, solve CAPTCHAs, or work around a block.
- No user question, journal text, or other personal data is ever sent to a crawler, PubMed, or a
  source site.
- A clinician reviews clinical content and the prompt precedence rule before it is enabled.
- The teammate who owns source permissions also owns the permission record and clinical sign-off.

## 1. Source taxonomy

### 1.1 `doc_type`

Every corpus document carries exactly one type:

| `doc_type` | Meaning | Authority |
| --- | --- | --- |
| `guideline` | National guidance, official clinical guidance, or a clinician-reviewed guideline note | Authoritative for doses, start/stop instructions, and urgent time windows |
| `book` | A published patient-education book or handbook | Background and plain-language explanation only |
| `education` | A patient-education page, brochure, or handout from a clinic, hospital, WHO, CDC, or similar body | Background and plain-language explanation only |
| `research` | A PubMed abstract or research summary | Background only; never a guideline |

Existing documents without `doc_type` are `guideline`. This keeps the current index working without
a re-index.

### 1.2 Corpus file header

Every ingestable `.md` or `.txt` file starts with this header, followed by a blank line and the body:

```markdown
---
title: Hướng dẫn điều trị dự phòng PrEP
version: 2024
language: vi
source: Bộ Y tế
doc_type: guideline
license: Government text; rewritten by the team
---
Paragraph one.

Paragraph two.
```

Rules:

- `title` is required and must be unique per `version` and `language`.
- `version` is required in practice. Use the edition/year for books, `PMID <n>, <year>` for PubMed,
  and `crawl-YYYY-MM-DD` for approved crawl pages.
- `language` is required and must be exactly `en` or `vi`.
- `source` is the publisher, programme, or page URL. It is shown in review records, not necessarily
  in the user-facing citation.
- `doc_type` is optional and defaults to `guideline`. Allowed values are `guideline`, `book`,
  `education`, `research`.
- `license` is optional in the parser but required for every `book` and `education` document.
- The body uses blank lines between paragraphs. The chunker packs whole paragraphs up to 900 runes.

### 1.3 Source record

Every source, whether ingested or only proposed, has one record with these fields:

```json
{
  "slug": "where-there-is-no-doctor",
  "title": "Where There Is No Doctor",
  "publisher": "Hesperian Health Guides",
  "edition": "2025",
  "language": "en",
  "doc_type": "book",
  "source_url": "https://hesperian.org/books-and-resources/",
  "license": "Hesperian non-commercial terms; digital indexing and translation require written permission",
  "license_url": "https://hesperian.org/about/copyright-and-permissions/",
  "permission_status": "permission_requested",
  "permission_scope": "digital indexing; Vietnamese translation",
  "permission_evidence": "docs/permissions/hesperian-2026-11-22.md",
  "reviewer": "TBD",
  "review_date": "",
  "notes": "Do not ingest until written permission is recorded."
}
```

`permission_status` is one of `cleared`, `permission_requested`, `permission_denied`, `hold`, or
`notes_only`. A source is ingestable only when the status is `cleared` and the evidence path exists.

### 1.4 Source tiers

| Tier | Source | Status | Licence / action |
| --- | --- | --- | --- |
| A | *Where There Is No Doctor*, Hesperian, 2025 | Permission required | Non-commercial copy/adapt with credit; written permission required for digital format and translation. Vietnamese edition listed in older printings; confirm current availability. |
| A | *Where Women Have No Doctor*, Hesperian, 2023/2026 | Permission required | Same Hesperian terms. Vietnamese availability not confirmed. |
| A | *Facts for Life*, 4th ed., UNICEF/WHO/UNESCO/UNFPA/UNAIDS/WFP/World Bank, 2010 | Cleared for non-commercial educational use with acknowledgement | Confirm the Vietnamese adaptation with UNICEF Vietnam before using a Vietnamese edition. |
| A | *Promoting Community Mental Health*, Hesperian, 2025 | Permission required | Same Hesperian terms. |
| B | WHO HIV/STI/PrEP patient materials | Cleared per item | `CC BY-NC-SA 3.0 IGO`; credit WHO, share adaptations under the same licence, no endorsement implication. Some electronic-database uses need `permissions@who.int`. |
| B | CDC/NIH PrEP, HIV and STI brochures | Cleared per item | Mostly US public domain; check third-party images and text. |
| B | MedlinePlus / HealthReach handouts | Item-level check | NLM content is usually public domain; confirm each item. |
| B | VAAC / Ministry of Health Vietnamese guides | Hold | Need permission and a clinical update. The 2010 home-care guide is dated and written for health workers. |
| C | OpenStax Anatomy/Pharmacology | Notes only | `CC BY-NC-SA`, but the terms explicitly prohibit LLM/generative-AI ingestion without written permission. |
| C | *Where There Is No Psychiatrist*, RCPsych, 2018 | Notes only | `CC BY-NC-ND`; ask `permissions@rcpsych.ac.uk` about indexing/embedding and Vietnamese translation. |
| C | Merck Manual Consumer Version, commercial Vietnamese health books, hospital-published books | Notes only | All rights reserved. Do not ingest. |

Tier A and Tier B are in scope. Tier C is documented for later outreach and must not enter the
corpus.

### 1.5 Permission workflow

1. The permission owner records the source in `docs/BOOK_CANDIDATES.md`.
2. They send the request and store the reply under `docs/permissions/`.
3. They update `permission_status`, scope, evidence path, and date.
4. Only `cleared` sources may be converted or ingested.
5. The clinical reviewer signs off the source text and the prompt precedence rule. Record the
   reviewer and date in `corpus-books/SOURCES.md`.

## 2. Corpus ingestion

### 2.1 Existing guideline and seed path

- `data-pipeline/data/curated/*.md` is the approved live backend input. The Python backend-sync job
  reads `.md` and `.txt` files directly from one directory and does not recurse.
- The backend-sync job skips unchanged checksums and replaces changed document chunks and Qdrant
  points.
- Go's embedded starter notes remain only for the offline `seed-check` utility; they are not loaded
  into the live backend.
- Do not put books or raw crawl pages in the curated directory.

### 2.2 Book path

Add a converter at `backend-go/tool/book2corpus.py` and pin its dependencies in
`backend-go/tool/requirements-book.txt`:

- `pymupdf` for PDF
- `ebooklib` for EPUB
- `beautifulsoup4` for HTML

Add one JSON manifest per book under `backend-go/corpus-books/manifests/`:

```json
{
  "slug": "where-there-is-no-doctor",
  "title": "Where There Is No Doctor",
  "edition": "2025",
  "language": "en",
  "source": "Hesperian Health Guides",
  "source_url": "https://hesperian.org/books-and-resources/",
  "license": "Hesperian non-commercial terms; written permission recorded in docs/permissions/...",
  "permission_status": "cleared",
  "permission_evidence": "docs/permissions/hesperian-2026-11-22.md",
  "doc_type": "book",
  "input": "raw/where-there-is-no-doctor-2025.pdf",
  "input_type": "pdf",
  "chapters": [
    {"title": "Chapter 1: A Healthy Home", "start_page": 1, "end_page": 20}
  ],
  "drop_pages": [1, 2, 3],
  "drop_table_pages": []
}
```

Converter behavior:

- Write one flat file per chapter to `corpus-books/en/*.md` or `corpus-books/vi/*.md`.
- Use a stable file name such as `where-there-is-no-doctor-01-a-healthy-home.md`.
- Add a corpus header with `doc_type: book` and the source licence.
- Strip images, TOC, index, repeated headers/footers, page numbers, and commercial boilerplate.
- Drop dose tables by default. A reviewer may restore a table only if a guideline passage supports
  it.
- Support `--check` to list chapters, page ranges, and output counts without writing.
- Refuse to write if `permission_status` is not `cleared`.
- Never embed books in the seed or the app binary.

Add Makefile targets:

```make
books:        ; python3 tool/book2corpus.py --manifest-dir corpus-books/manifests --out corpus-books
# After review, move approved files into ../data-pipeline/data/curated and run the backend-sync Compose service.
```

Do not commit raw books or generated book text. Add these to `.gitignore`:

```gitignore
backend-go/corpus-books/raw/**
backend-go/corpus-books/en/**
backend-go/corpus-books/vi/**
```

Commit only the manifests and `corpus-books/SOURCES.md`.

### 2.3 PubMed path and cache

`advisor pubmed <dir>` remains review-first. It writes one corpus file per article plus
`_review.csv`. Add `doc_type: research` to the header. The export never syncs by itself; approved
files must be moved to the Python curated directory and loaded through the backend-sync Docker job.

PubMed must also be cached, so a repeated export does not re-query NCBI for articles the team
already has, and so an NCBI outage does not stop a run that has usable cached data. The cache is
operational data, not corpus content: it is never ingested, never committed, and never contains
user questions.

#### 2.3.1 Cache location and settings

| Setting | Default | Purpose |
| --- | --- | --- |
| `PUBMED_CACHE` | `on` | `off` disables the cache explicitly. |
| `PUBMED_CACHE_DIR` | `./corpus-pubmed-cache` | Cache root. Add it to `.gitignore`. |
| `PUBMED_SEARCH_CACHE_TTL` | `24h` | How long a search result is fresh. |
| `PUBMED_ARTICLE_CACHE_TTL` | `168h` | How long an article is fresh. Retractions can change, so this is not permanent. |
| `PUBMED_CACHE_ONLY` | `false` | When true, use only the cache and make no NCBI request. |

If the cache directory cannot be created, fail with a clear error unless `PUBMED_CACHE=off` is set.
Do not silently continue without a cache.

#### 2.3.2 Cache layout

```text
corpus-pubmed-cache/
  articles/
    pmid-111.json
    pmid-222.json
  searches/
    <sha256-of-canonical-search-key>.json
```

Each file is JSON with a schema version and fetch time:

```json
{
  "schema": 1,
  "fetched_at": "2026-11-22T10:00:00Z",
  "pmid": "111",
  "article": {
    "PMID": "111",
    "Title": "...",
    "Sections": [{"Label": "Background", "Text": "..."}],
    "Journal": "...",
    "Year": 2023,
    "DOI": "...",
    "Language": "eng",
    "PubTypes": ["Randomized Controlled Trial"],
    "Retracted": false
  }
}
```

```json
{
  "schema": 1,
  "fetched_at": "2026-11-22T10:00:00Z",
  "search": {
    "term": "fixed team query",
    "max": 20,
    "min_year": 2015
  },
  "pmids": ["111", "222"]
}
```

Rules:

- The search key is a SHA-256 of the canonical query fields (`term`, `max`, `min_year`, `db`,
  `sort`). Do not include the email or API key.
- The article key is the PMID. Do not include the query.
- Bump `schema` when the `Article` parser or cache shape changes; old entries are ignored and
  rewritten.
- Write with a temporary file plus rename so a crash cannot leave a partial JSON file.
- Use `0700` for directories and `0600` for files.
- Cache only successful responses. Do not cache network errors, HTTP errors, or malformed answers.
- An empty search result is a valid cache entry for the search TTL.
- Never read `pmid-*.md` from the output folder as a cache. Those files are review artifacts and
  may have been edited or deleted by a clinician.

#### 2.3.3 Search behavior

1. Compute the canonical search key.
2. If a fresh cache entry exists, return its PMIDs without an NCBI request.
3. If the entry is stale or missing, call `esearch`.
4. On success, write the search cache and return the PMIDs.
5. On network/HTTP failure:
   - if a stale cache entry exists, return it and log `pubmed: using stale search cache`;
   - otherwise return the error.
6. In `PUBMED_CACHE_ONLY` mode, never call NCBI. Return the cached entry even if stale; if there
   is no entry, return a clear `no cached search result` error.

#### 2.3.4 Fetch behavior

1. Validate PMIDs and dedupe them.
2. Read the article cache for every requested PMID.
3. Split the set into fresh, stale, and missing.
4. If not in cache-only mode, fetch only the missing and stale PMIDs, in batches of at most 200.
5. On a successful fetch:
   - write every returned article to the cache;
   - return fresh cached articles plus newly fetched articles in the requested order;
   - if an article is missing from the response, record it as a miss, not a crash.
6. On a network/HTTP failure:
   - return every fresh or stale cached article that matches the request;
   - record the remaining PMIDs as `not fetched: PubMed unavailable and not cached`;
   - do not retry more than the existing four-attempt limit.
7. In `PUBMED_CACHE_ONLY` mode:
   - return cached articles, including stale ones;
   - record missing PMIDs as misses;
   - make no NCBI request.

`Export` must add the misses to `_review.csv` with a clear decision such as
`left out: not fetched, not cached, PubMed unavailable`, so a reviewer can see what is missing.
A partial cache hit must not silently look like a complete run.

#### 2.3.5 Report and logging

Extend `Report` with cache counters:

- `SearchHits`, `SearchMisses`, `StaleSearches`
- `ArticleHits`, `ArticleMisses`, `StaleArticles`
- `NotFetched` (PMIDs with no data)

Log counts and outcomes, never cache contents, API keys, or email addresses. Cache files contain
only fixed team queries and public article metadata.

#### 2.3.6 Cache tests

Add tests that:

- run the same export twice against a fake NCBI server and assert the second run makes zero
  `esearch`/`efetch` calls;
- warm the cache, make the server return `500`, and assert the run still writes the cached article;
- verify a stale entry is used only after a failed refresh;
- verify `PUBMED_CACHE_ONLY` makes no request and fails clearly on a miss;
- verify a corrupt cache file is ignored and re-fetched;
- verify the search key changes when `max` or `min_year` changes;
- verify no API key or email appears in a cache file;
- verify a partial fetch writes the misses to `_review.csv`.

### 2.4 Data model changes

Add a migration `backend-go/internal/store/migrations/0003_doc_type.sql`:

```sql
ALTER TABLE corpus_documents
  ADD COLUMN doc_type VARCHAR(32) NOT NULL DEFAULT 'guideline',
  ADD COLUMN license VARCHAR(255) NOT NULL DEFAULT '';

ALTER TABLE corpus_documents
  ADD CONSTRAINT corpus_documents_doc_type_chk
  CHECK (doc_type IN ('guideline', 'book', 'education', 'research'));
```

Update:

- `internal/corpus/corpus.go`: add `DocType` and `License` to `Doc`; add `DocType` to `Chunk`;
  parse `doc_type` and `license`; default missing `doc_type` to `guideline`; reject unknown values.
- `internal/store/corpus.go`: persist and upsert `doc_type` and `license`.
- `internal/corpus/corpus_test.go`: cover the default, all four values, an invalid value, and
  `Chunk.DocType` propagation.

## 3. Retrieval and prompt precedence

### 3.1 Qdrant

- Add `doc_type` to the Qdrant payload on every point.
- Add a keyword payload index for `doc_type` in `search.Index.Ensure`.
- Do not return early when the collection already exists. Read `CollectionInfo.PayloadSchema` and
  create only missing indexes for `language`, `document_id`, and `doc_type`.
- Old points without `doc_type` are treated as `guideline` in the guideline filter with
  `IsEmpty("doc_type")`. No backfill is required.
- When reading a point with an empty `doc_type`, normalize it to `guideline` before putting it in a
  `Passage`.

### 3.2 Search

Change `advisor.Searcher` and `search.Index.Search` to accept `docTypes []string`.

In `advisor.Pipeline.Ask`:

1. Search `guideline` for the question language.
2. Search `book`, `education`, `research` for the question language.
3. If either group has fewer than `MinCandidates`, search that group across all languages and
   merge/dedupe by passage ID.
4. Merge guideline results first, then background results, deduped by ID.
5. A guideline-search error is fatal (`ErrUnavailable`).
6. A background-search error is soft: log it and continue with guidelines.
7. If there are no guidelines but there is background, answer from background with the prompt
   caution.
8. If there is nothing at all, return `ErrNoEvidence`.

The reranker still chooses the final `TopN` from the merged set. If the reranker is unavailable,
the guideline-first order is the safe fallback.

### 3.3 Prompt

- Add `type="..."` to each `<passage>` tag in `internal/advisor/prompt.go`.
- Bump the version comment in `internal/advisor/prompts/system.md`.
- Add these rules:
  - `guideline` passages are authoritative for doses, start/stop instructions, and urgent time
    windows.
  - `book` and `education` passages are background only.
  - Never use a dose or safety threshold from a background passage unless a guideline passage says
    the same.
  - If only background passages are available and they do not support a safe answer, defer to a
    clinic or hotline.
- The clinical reviewer must sign off the prompt diff before it is enabled.

### 3.4 Tests

Update `internal/advisor/pipeline_test.go` and `internal/corpus/corpus_test.go` for:

- the new `Search` signature;
- guideline + background merge;
- guideline-first ordering without a reranker;
- background-only evidence;
- per-group language fallback;
- background search failure not blocking;
- prompt type labels;
- `doc_type` default and validation.

## 4. Crawler design

The crawler is deliberately not a general crawler. It fetches only a hand-picked URL list, follows
no links, and only visits allowed hosts.

### 4.1 Commands

```text
gamatachi-pipeline discover <site> --out-file <urls-file> [--max-urls N]
gamatachi-pipeline crawl --seed-file <urls-file> --out-dir <raw-dir>
gamatachi-pipeline triage --input-dir <raw-dir> --out-dir <review-dir> [--bert-threshold N]
```

The Python `data-pipeline` CLI owns all three stages. `discover` lists URLs from the site's own
sitemaps, and a human trims that file before `crawl` fetches only the selected pages. Crawl writes
quarantined Markdown `.raw` files; `triage` filters them into separate review drafts. None of these
commands ingests or exports to MySQL, Qdrant, or mobile distributors.

### 4.2 Configuration

| Setting | Default | Rule |
| --- | --- | --- |
| `CRAWL_CONTACT` | required | Email or URL shown in the User-Agent. |
| `CRAWL_DELAY` | `3s` | At least `1s` between requests to the same host. |
| `CRAWL_JITTER` | equal to `CRAWL_DELAY` | Random extra pause of `0..CRAWL_JITTER`. |
| `CRAWL_ALLOW_HOSTS` | empty | Comma-separated extra hosts. A `www.` variant is allowed automatically. |
| `CRAWL_SKIP_WORDS` | empty | Extra lower-case title words that mark a page as news. |
| `CRAWL_MAX_URLS` | `500` | `1..5000`; most addresses `discover` lists. |

The Python collector keeps the current curated default-host list. Add hosts only after checking the
address and its reuse terms.

### 4.3 Politeness and safety

- Identify as `GaamtachiResearchBot` with the contact in the User-Agent.
- Obey `robots.txt`, including `Allow` overrides.
- Cache robots rules per scheme/host.
- Use a 30-second HTTP timeout and a 2 MB page limit.
- On `429` or `503`, honour `Retry-After` with a 10-minute cap.
- Stop asking a host after two `403` or `429` responses.
- Do not use a browser disguise, proxy, CAPTCHA solver, or alternate hostname to bypass a block.
- If a site blocks the crawler, record it and contact the owner. Do not change the crawler to get
  around it.

### 4.4 Discover

- Read `robots.txt` and the `Sitemap:` lines it names. Fall back to `/sitemap.xml`.
- Follow sitemap indexes up to depth 3, at most 300 sitemap files, and 20 MB per sitemap.
- Accept only allowed hosts and URLs allowed by `robots.txt`.
- Drop URLs whose path matches the news/admin filter.
- Return at most `CRAWL_MAX_URLS` addresses.
- Save only addresses, never page text.

### 4.5 Crawl raw output

Raw output uses `.raw` so the Python backend-sync job cannot accidentally read it. It reads only
`.md` and `.txt`, so `.raw` is ignored by design. It also rejects review drafts before ingestion.

Write `<raw-dir>/<host>-<path>.raw` with:

```markdown
---
source: https://example.vn/benh/sot-xuat-huyet
title: Sốt xuất huyết
retrieved: 2026-11-22
language: vi
notice: Raw crawl material for review. Do not ingest. The page belongs to its publisher.
---

<clean markdown body>
```

Rules:

- Sanitize the file name to lower-case ASCII, `-` separators, and a 90-character cap.
- Skip a file that already exists so a long run can be resumed.
- Write `0644`.
- Preserve `source`, `title`, `retrieved`, `language`, and `notice`.
- Detect `language` from `<html lang="...">`, then from the host (Vietnamese hospital/legal sites
  `vi`; WHO/CDC/NIH/FDA/ECDC/EMA/Australian sites `en`). If neither is clear, use `unknown` and
  require a reviewer override.
- Do not add `doc_type`, `version`, or `license` to a raw file. It is not corpus content.

Update the crawler tests to expect `.raw`, the lowercase header keys, and the new notice. Remove the
stale test expectation of `.md` and uppercase `SOURCE:`.

### 4.6 News filter

Keep the current cautious filter:

- Path markers: jobs, students, tenders, promotions, prices, booking, accounts, about/contact,
  doctor directories, events, announcements, community, media, legal pages.
- Title markers: ceremonies, openings, partnerships, awards, charity, visits, conferences,
  promotions, recruitment, press, and English equivalents.
- Match whole words, not substrings.
- Keep a disease article even if it is filed under a news section.
- Allow extra markers with `CRAWL_SKIP_WORDS`.

Do not make the filter more aggressive without tests. False negatives are cheaper than losing a
medical page.

### 4.7 Triage

`gamatachi-pipeline triage --input-dir <raw-dir> --out-dir <review-dir>` reads Markdown and legacy
JSON `*.raw` files and writes review drafts to `review-dir`. The output directory must be separate
from the raw input and must not be used as an ingest directory.

Cascade:

1. **Structural gate.** Reject index/directory pages by link density and pages with too little
   readable text.
2. **Classical NLP.** Score clinical vs administrative terms with the existing lexicons.
3. **Dual-BERT gray zone.** Use PhoBERT for Vietnamese and PubMedBERT for English on ambiguous
   documents. The existing threshold is `0.48`; keep it configurable and record it in the summary.
4. **Clean.** Remove commercial boilerplate, appointment prompts, hotline CTAs, and other
   non-clinical lines. Never remove clinical warnings or dose text silently.

If the Python/BERT environment is unavailable, keep only confident classical passes and leave the
gray zone unapproved. Do not auto-approve gray-zone documents.

Triage output is a review draft, not approved corpus content. Write one `.md` per accepted candidate
with a corpus-compatible header. Set `doc_type: education` by default, keep
`permission_status: pending`, and mark the license for review:

```markdown
---
title: Sốt xuất huyết
version: crawl-2026-11-22
language: vi
source: https://example.vn/benh/sot-xuat-huyet
doc_type: education
license: REVIEW REQUIRED
permission_status: pending
---
...
```

The reviewer must:

- confirm `doc_type` is `education` for hospital/patient pages, or set `guideline` only for official
  Ministry of Health/WHO guidance;
- set `license` to the actual terms;
- change `permission_status` from `pending` to `cleared` only after permission and evidence are
  confirmed;
- remove dose tables unless a guideline supports them;
- record the source and reviewer in `corpus-books/SOURCES.md`;
- move the approved file to `data-pipeline/data/curated/` and then run the backend-sync Compose
  service from `backend-go/` with `docker compose --env-file .env -f ../docker-compose.yml run
  --build --rm backend-sync backend-sync --input-dir /data/curated`.

The Python parser must reject `license: REVIEW REQUIRED` and any explicit permission status other
than `cleared`, so a triage draft cannot be ingested by accident. Never mount `corpus-crawl/` or
`corpus-crawl-review/` as the backend-sync input.

### 4.8 Crawler tests

Add or update tests for:

- `.raw` output and the raw header;
- backend-sync ignoring `.raw`;
- language detection from `html lang` and host;
- `robots.txt` allow/disallow;
- delay plus jitter;
- `Retry-After` and the two-refusal stop;
- host allow-list and `www.` handling;
- news filter true positives and cautious false positives;
- sitemap discovery, depth/size limits, and no page text;
- triage structural, lexicon, and gray-zone behavior with small fixtures;
- no raw file ever reaching the corpus loader.

## 5. Implementation order

1. `corpus`: add `DocType`/`License`, parsing, defaults, validation, `Chunk.DocType`, tests.
2. `store`: migration `0003_doc_type.sql`, `Save` upsert, tests where practical.
3. `search`: `doc_type` payload/index, filter with `IsEmpty` fallback, `Passage.DocType`, tests.
4. `advisor`: two-group retrieval, fallback, merge, prompt labels, system prompt, tests.
5. `pubmed`: write `doc_type: research`; add the search/article disk cache, stale-if-error
   behavior, cache-only mode, report counters, and tests.
6. `tool/book2corpus.py` and `requirements-book.txt`: converter, `--check`, manifests, Makefile.
7. `data-pipeline`: bounded discovery, reviewed URL lists, safe crawl output, and triage drafts.
8. Add corpus-parser rejection for review-required and pending drafts; verify raw isolation.
9. Remove the Go crawler/classifier commands and packages; update Python/backend usage docs.
10. Verification: Python tests, `go vet ./...`, `go test ./...`, `go run ./cmd/seedcheck`, converter
    smoke test, and one manual ingest of explicitly approved files into a test database.

## 6. Acceptance criteria

- A book with `doc_type: book` can be converted, reviewed, ingested, retrieved, and cited.
- A guideline question still prefers guideline passages even when book passages are present.
- A book-only question can be answered from background passages, with the prompt caution and a
  clinic/hotline deferral when the background does not support a safe answer.
- A document without `doc_type` still behaves as a guideline.
- Python `discover`, `crawl`, and `triage` are separate reviewable stages; crawl fetches only the
  manually selected URL list and writes quarantined Markdown `.raw` files.
- The Python backend-sync parser rejects `license: REVIEW REQUIRED` and any explicit `permission_status` other than
  `cleared`.
- Backend sync ignores `.raw` crawl files.
- No raw book or generated book text is committed to git.
- No Tier A source is ingested before `permission_status` is `cleared`.
- Tier C sources are absent from the corpus.
- A second PubMed export with unchanged queries makes no NCBI request.
- A PubMed outage still produces the cached articles and records uncached PMIDs in `_review.csv`.
- The crawler never bypasses a block and never sends user data.
- All new and existing tests pass.

## 7. Open items

- Hesperian written permission for digital indexing and Vietnamese translation.
- UNICEF Vietnam confirmation of a Vietnamese *Facts for Life* edition.
- Item-level checks for MedlinePlus/HealthReach.
- Clinical sign-off on the prompt precedence rule and dose-table exclusions.
- First crawl batch and first Tier B batch, chosen by the permission/clinical owner.
- Whether the default PubMed cache TTLs (`24h` search, `168h` articles) are right for the team's
  refresh cadence.
- Whether to add a separate `RETRIEVE_K_BACKGROUND` setting if the doubled candidate count makes
  the reranker slow.
