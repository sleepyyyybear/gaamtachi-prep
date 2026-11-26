---
sessionId: session-261126-092753-xjvt
---

# Requirements

### Overview & Goals
Move the `discover`, `crawl`, and `triage` workflow from `backend-go` into the existing Python `data-pipeline` CLI, preserving the Go implementation’s crawler safeguards and full triage cascade. Remove the Go crawler/classifier commands and implementation after the Python path is covered.

### Scope
- Add separate `gamatachi-pipeline discover`, `crawl`, and `triage` stages, connected by reviewable files rather than an autonomous end-to-end crawl.
- Preserve the human URL-selection checkpoint after sitemap discovery; fetch only selected URLs and follow no page links.
- Keep crawled material isolated as `.raw`; triage writes review drafts to a separate directory and never ingests or exports them directly.
- Require explicit permission and clinical review before a draft can enter an approved corpus. Reject `license: REVIEW REQUIRED` at the Go corpus parser boundary.
- Out of scope: general-purpose crawling, bypassing site blocks, changes to other collectors or mobile/backend distributors, and automatic corpus ingestion.

### Acceptance Criteria
- Python discovery and crawl preserve host allow-lists, `robots.txt`, contact-identifying User-Agent, per-host delay/jitter, response backoff/refusal stops, sitemap limits, and cautious news filtering.
- New crawls use the documented quarantined Markdown `.raw` contract; triage can also read existing JSON `.raw` files produced by the current Python collector.
- Triage preserves the structural → classical lexicon → Dual-BERT cascade; unavailable BERT models leave gray-zone material unapproved.
- Review drafts cannot be loaded as corpus content until a reviewer replaces review-required metadata and explicitly approves them.
- `backend-go` no longer provides crawler or triage commands, packages, or Makefile shortcuts.

# Technical Design

### Current Implementation
`backend-go/cmd/advisor/main.go` wires `advisor discover`, `crawl`, and `triage` to `internal/webcrawl` and `internal/classifier`. The Go crawler in `backend-go/internal/webcrawl/crawl.go`, `discover.go`, and `extract_md.go` implements the safety and extraction behavior; `internal/classifier/pipeline.go` and `lexicon.go` implement structural/lexicon gates, while `triage.go` runs `bert_triage.py` for gray-zone documents.

The target package already has an `argparse` CLI in `data-pipeline/pipeline/cli.py`, a basic `WebCollector` in `pipeline/collectors/web.py`, a simpler `TriageClassifier` and `ContentCleaner` in `pipeline/processors/`, and backend export support through `BackendCorpusDistributor`. Its current crawler/triage use JSON `.raw` files and do not yet match the Go protections or full cascade. `data-pipeline/pyproject.toml` already includes `torch` and `transformers` for the semantic stage. The project’s source-of-truth workflow and review gates are in `docs/SOURCES_AND_CRAWLER_SPEC.md`.

### Key Decisions
- Keep the existing Python CLI and file-based stages; do not introduce a service or retain a Go worker. Share the crawler policy between discovery and fetch operations, and preserve the `CRAWL_*` settings and their documented constraints.
- Use the crawler spec’s Markdown `.raw` format as the canonical output, including the raw-material notice and required metadata. Keep a compatibility reader for legacy JSON `.raw` files so existing pipeline data remains triageable.
- Port the Go triage cascade into `pipeline/processors/triage.py` and a focused semantic helper. Keep PhoBERT/PubMedBERT gray-zone classification, the configurable `0.48` threshold, and the fail-closed behavior when models are unavailable.
- Write triage results only as review drafts in a distinct directory, marked `license: REVIEW REQUIRED`; preserve pending permission status and never route them directly through `BackendCorpusDistributor`. Make `backend-go/internal/corpus/corpus.go` reject review-required licenses as specified.

### Architecture Diagram
```mermaid
graph LR
CLI[Pipeline CLI] --> DISC[Discover]
DISC --> URL[Human URL review]
URL --> CRAWL[Crawl selected URLs]
CRAWL --> RAW[Quarantined raw files]
RAW --> TRIAGE[Structural lexicon BERT triage]
TRIAGE --> DRAFT[Review drafts]
DRAFT --> HUMAN[Permission and clinical review]
HUMAN --> APPROVED[Approved corpus files]
APPROVED --> DIST[Existing distributors]
```

### File Structure
- Modify `data-pipeline/pipeline/cli.py` to add `discover` and connect each stage through files; accept the discovery text list while retaining support for existing JSON seed lists.
- Extend `data-pipeline/pipeline/collectors/web.py` with sitemap discovery, shared policy checks, Go-equivalent crawl protections, and canonical `.raw` writing; add `data-pipeline/pipeline/processors/semantic_triage.py` and update `pipeline/processors/triage.py`/`cleaner.py` for cascade and draft output.
- Add `data-pipeline/tests/test_discovery.py` and `test_web.py`; extend `data-pipeline/tests/test_triage.py` for cascade, compatibility input, and fail-closed behavior.
- Remove crawler/classifier command wiring from `backend-go/cmd/advisor/main.go`, crawler targets from `backend-go/Makefile`, and the now-unreferenced `backend-go/internal/webcrawl/` and `backend-go/internal/classifier/` packages.
- Update `backend-go/internal/corpus/corpus.go` and its tests to reject `license: REVIEW REQUIRED`; update `backend-go/README.md`, `data-pipeline/README.md`, and `docs/SOURCES_AND_CRAWLER_SPEC.md` to document the Python commands and ownership.

# Testing

### Validation Approach
Use local test HTTP servers and fixtures only; do not make real external crawl requests. Assert equivalence with the Go crawler/classifier behavior and the source spec’s review boundaries.

### Key Scenarios
- Discovery follows `robots.txt` sitemap hints or the fallback sitemap, honors host/robots rules and depth/file/size/URL caps, filters excluded paths, and writes URLs only for human review.
- Crawl rejects non-allowlisted or robots-disallowed URLs, uses the required contact User-Agent, applies host pacing/jitter and `Retry-After`, stops after repeated refusals, respects page-size limits, resumes existing files, and does not follow page links.
- Crawl output has the canonical `.raw` metadata/notice and remains ignored by the Go corpus loader; legacy Python JSON `.raw` fixtures remain readable by triage.
- Triage fixtures cover structural rejects, classical fast passes/rejects, gray-zone BERT decisions, cleaning, and model-unavailable behavior; no gray-zone item is approved without semantic evaluation.
- A generated review draft marked `license: REVIEW REQUIRED` is rejected by `corpus.Parse`; approved metadata remains a deliberate human step.

### Test Changes
Add Python unit tests for discovery and web collection, extend triage tests with deterministic/stubbed semantic inference, and add Go corpus parser tests for review-required drafts and raw-file isolation. Run Python tests plus `go vet ./...` and `go test ./...` after Go command/package removal.

# Delivery Steps

### ✓ Step 1: Add sitemap discovery to the Python CLI
`gamatachi-pipeline discover` writes a bounded, human-reviewable list of sitemap URLs without fetching page content.
- Add a `discover` subcommand in `data-pipeline/pipeline/cli.py` and implement sitemap parsing through `WebCollector` in `pipeline/collectors/web.py`.
- Reuse the crawler’s host allow-list, `robots.txt`, request identity, pacing, and refusal/backoff policy for sitemap requests.
- Enforce sitemap recursion, byte, file-count, and URL-count limits; write one URL per line for manual trimming.
- Add local-server tests for sitemap indexes, robots filtering, host rejection, limits, and no page-text fetches.

### ✓ Step 2: Port safe crawling and raw output to Python
The Python `crawl` stage fetches only reviewed URLs with Go-equivalent safeguards and writes quarantined `.raw` files.
- Extend `data-pipeline/pipeline/collectors/web.py` with Go-equivalent HTTP timeouts and page limits, `CRAWL_CONTACT`, allow-list and `www.` handling, robots rules, delay/jitter, `Retry-After`, refusal stops, cautious news filtering, and extraction.
- Write the source-spec Markdown `.raw` contract and preserve resumability; retain parsing of the current JSON seed-list format while accepting discovery’s text URL list.
- Add `data-pipeline/tests/test_web.py` coverage using local servers for policy, extraction, output metadata, and refusal/backoff behavior.

### ✓ Step 3: Port triage cascade and review-draft output
The Python `triage` stage reproduces the Go cascade while producing review-only drafts in a separate directory.
- Port structural and lexicon decisions into `data-pipeline/pipeline/processors/triage.py`; add `pipeline/processors/semantic_triage.py` for PhoBERT/PubMedBERT gray-zone evaluation and configurable threshold handling.
- Read canonical Markdown `.raw` plus legacy JSON `.raw`; reuse or extend `ContentCleaner` without silently removing clinical warnings or dose text.
- Preserve fail-closed semantics when BERT models are unavailable and emit review drafts marked `license: REVIEW REQUIRED` without clearing permission status or exporting directly to a distributor.
- Extend `data-pipeline/tests/test_triage.py` with fixtures and stubbed model tests for decisions, cleaning, compatibility, and review metadata.

### ✓ Step 4: Block review drafts at ingestion
The Go corpus parser rejects review-only Markdown drafts and continues ignoring raw crawler files.
- Update `backend-go/internal/corpus/corpus.go` to fail clearly when `license: REVIEW REQUIRED` is present.
- Add parser tests for the rejection and for `.raw` files remaining outside the corpus load set.
- Verify Python-generated drafts remain review artifacts until metadata is explicitly approved.

### ✓ Step 5: Prune Go crawler ownership and update usage docs
The backend Go module no longer exposes discovery, crawling, or triage, and project documentation points to the Python pipeline.
- Remove the three command handlers/imports from `backend-go/cmd/advisor/main.go`, remove `crawl`/`discover` targets from `backend-go/Makefile`, and delete the now-unreferenced `internal/webcrawl` and `internal/classifier` packages after Python coverage is in place.
- Update `backend-go/README.md`, `data-pipeline/README.md`, and `docs/SOURCES_AND_CRAWLER_SPEC.md` with `gamatachi-pipeline` commands, the `.raw` contract, and the human approval gates.
- Run Python tests, `go vet ./...`, and `go test ./...` to confirm the new owner works and the pruned Go backend builds cleanly.