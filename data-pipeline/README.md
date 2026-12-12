# Gaâmtachi Data Pipeline

Centralized data processing module for **Gaâmtachi**, operating as an outer peer service to `flutter/` and `backend-go/`.

## Architecture & Flow

```
[Raw Sources]
  ├── Web Crawls (HTML → quarantined Markdown .raw)
  ├── Medical Books (cleared PDF files)
  └── PubMed E-utilities (API Cache / JSON)
         │
         ▼
[Pipeline Processors]
  ├── Noise Cleaner (Strips CTAs, navigation, empty links)
  ├── Structural & Link-Density Gate
  ├── Medical / administrative lexicon triage
  └── Local PhoBERT / PubMedBERT gray-zone triage
         │
         ▼
[Corpus Distributors]
  ├── Backend Distributor (Markdown + YAML frontmatter for Go Advisor / Qdrant)
  └── Mobile Distributor (EmbeddingGemma 2 embeddings + Zvec, packaged as a Flutter asset)
```

## Setup

For local development on Intel macOS, use the Conda environment. It installs PyTorch from
`conda-forge` and the project dependencies with pip:

```bash
conda env create --file environment-intel.yml
conda activate gamatachi-data-pipeline-intel
```

Run the local CLI with `gamatachi-pipeline ...` or `python -m pipeline.cli ...`. The `uv.lock` and
`uv` setup are for the Docker/Kiri workflow only; do not use `uv sync` for local Intel development.

## Workflow

The web workflow is deliberately staged: sitemap discovery writes URLs for manual selection; crawl
fetches only that reviewed list and writes quarantined Markdown `.raw` files; triage runs the
structural → lexicon → Dual-BERT cascade and writes candidate review drafts into a separate
directory. New `.raw` files use the source spec's Markdown contract; triage also reads legacy JSON
`.raw` files. A triage pass is not permission or clinical approval.

Set `CRAWL_CONTACT` before discovery or crawl. The allow-list, `robots.txt`, request pacing and
jitter, response limits, `Retry-After`, and refusal stops are shared across both stages. If a site
blocks requests, do not work around the block.

```bash
# Discover sitemap URLs, then manually review and trim the output file
export CRAWL_CONTACT=you@example.org
gamatachi-pipeline discover https://vinmec.com --out-file data/review-input/vinmec.txt

# Crawl only the URLs kept by a human reviewer; no page links are followed
gamatachi-pipeline crawl --seed-file data/review-input/vinmec.txt --out-dir data/raw/web

# Keep triage results separate from both raw input and approved corpus files
gamatachi-pipeline triage --input-dir data/raw/web --out-dir data/review-drafts

# After permission and clinical review, update the draft metadata and move approved files to
# data/curated by hand. seed-all prepares backend, SQLite, and mobile exports; live MySQL/Qdrant
# writes use the dedicated backend-sync Docker image described below.
gamatachi-pipeline seed-all
```

`seed-all` reads existing `*.md` files from `data/curated`; it does not crawl, fetch, triage, or
approve documents. Keep `.raw` inputs and review drafts out of `data/curated`. Its default outputs
are `../backend-go/corpus-markdown/`, `data/corpus.sqlite`, and
`../flutter/assets/models/knowledge_corpus.zvec.bundle` (plus its `.sha256` sidecar).

## CLI Commands

```bash
# Sitemap discovery and safe crawl (requires a reviewed URL list between stages)
gamatachi-pipeline discover https://vinmec.com --out-file data/review-input/vinmec.txt
gamatachi-pipeline crawl --seed-file data/review-input/vinmec.txt --out-dir data/raw/web

# Convert cleared medical book PDFs to Markdown. See the manifest note below.
gamatachi-pipeline books --input-dir data/raw/books --out-dir data/curated

# Fetch PubMed abstracts; responses are cached under .cache/pubmed
gamatachi-pipeline pubmed --term "HIV PrEP adherence" --out-dir data/curated

# Triage crawled .raw documents to review-only drafts (default BERT threshold: 0.48)
gamatachi-pipeline triage --input-dir data/raw/web --out-dir data/review-drafts

# Export to Backend Go corpus
gamatachi-pipeline export-backend --input-dir data/curated --out-dir ../backend-go/corpus-markdown

# Build SQLite for direct Qdrant indexing
gamatachi-pipeline export-sqlite --input-dir data/curated --db-file data/corpus.sqlite
gamatachi-pipeline index-qdrant --db-file data/corpus.sqlite --qdrant-url http://localhost:6333

# Build the precomputed Flutter Zvec asset bundle
gamatachi-pipeline export-mobile --input-dir data/curated
```

## Optional English/Vietnamese translation

Pass `--translate` to `crawl`, `pubmed`, `books`, or `seed-all` to request a counterpart in the
other language through Google AI Studio. Set `GEMINI_API_KEY` first; `TRANSLATION_MODEL` can
override the default `gemini-3.8-flash` model. For example:

```bash
export GEMINI_API_KEY=your-google-ai-studio-api-key
gamatachi-pipeline seed-all --translate
gamatachi-pipeline pubmed --term "HIV PrEP adherence" --translate
gamatachi-pipeline crawl --seed-file data/review-input/vinmec.txt --translate
```

`seed-all --translate` keeps curated inputs unchanged, writes generated Markdown to
`data/translations` (override with `--translation-dir`), and includes generated counterparts in
the backend, SQLite, and mobile outputs. Existing `-en`/`-vi` filename pairs are not translated
again, and unchanged generated translations are reused for the same source content and model. The
`crawl --translate` counterpart remains a quarantined `.raw` file for the normal triage
and review workflow. PubMed and book translations are exported beside their originals. Google
translations are machine-generated and are not clinical review or approval; verify them before
relying on their medical content. The Docker runner forwards `GEMINI_API_KEY` and
`TRANSLATION_MODEL` from the host when set.

## Live backend synchronization

The live MySQL/Qdrant operation is packaged separately from the general data-preparation image.
Compose runs the one-shot backend-sync image before the Go API; rerun it from `backend-go/` after
updating approved content:

```bash
cd ../backend-go
docker compose --env-file .env -f ../docker-compose.yml run --build --rm \
  backend-sync backend-sync --input-dir /data/curated

# Re-embed unchanged documents while rebuilding a fresh collection
QDRANT_COLLECTION=knowledge_base-v2 docker compose --env-file .env -f ../docker-compose.yml run --build --rm \
  backend-sync backend-sync --input-dir /data/curated --force-reembed
```

For standalone operator use, `run-backend-sync.sh` runs the Python CLI through `uv`, while
`run-backend-sync-in-conda.sh` runs it in the Intel macOS Conda environment. The Conda environment
includes the backend-sync dependencies; update an existing environment after changing its
definition with `conda env update --file environment-intel.yml`. Provide `DATABASE_URL`,
`DATABASE_ADMIN_URL`, embedding, and Qdrant settings in the environment or with `--env-file`; the
configured MySQL and Qdrant endpoints must be reachable from the host. For example, from
`data-pipeline/`:

```bash
./run-backend-sync-in-conda.sh --env-file ../.env
```

Set `QDRANT_TLS=true` in the environment when connecting to Qdrant Cloud if the env file does not
enable TLS.

The bilingual app-usage guides, `data/curated/gaamtachi-app-guide-en.md` and
`data/curated/gaamtachi-app-guide-vi.md`, are included in this standard mobile export. They use
`doc_type: education` and `category: app_guide` and describe the app's default user-facing flows.
Keep non-default features out of the guides; rebuild the bundle after updating either guide.

Triage drafts carry `license: REVIEW REQUIRED` and `permission_status: pending`. The Python backend
parser rejects both review-required licenses and explicitly non-cleared permission statuses. A
permissions owner and clinician must approve the source and content before a reviewer changes those
fields and moves a draft into `data/curated`; `seed-all` and the backend-sync job are for approved
files only. Triage records the configured threshold in its summary; override it with `--bert-threshold`.

For `books`, place a `manifest.json` in the input directory with metadata keyed by each PDF filename;
set `permission_status` to `cleared` only when you have verified permission to use that book. The
current CLI defaults a missing manifest entry to `cleared`, so do not rely on that default as a
rights check. For example:

```json
{
  "example.pdf": {
    "title": "Example medical book",
    "permission_status": "cleared",
    "license": "Verified license",
    "language": "en"
  }
}
```

## Run in Docker (Kiri)

`run-in-docker.sh` builds the Python 3.14 pipeline image and runs `seed-all` by
default. This exports the curated corpus to backend Markdown and SQLite, and
generates the Flutter Zvec bundle:

```bash
# Uses the Docker context named "kiri" by default
./run-in-docker.sh

# Enable all available NVIDIA GPUs if the Kiri daemon supports them
./run-in-docker.sh --gpus all

# Override the context when running from a different Docker host
./run-in-docker.sh --docker-context default
```

The runner mounts the repository at `/workspace`, so generated files are written
to the usual `backend-go/`, `data-pipeline/data/`, and `flutter/` paths. The
Hugging Face model cache is kept in the Docker volume
`gamatachi-pipeline-hf-cache`. To run another CLI stage, pass its normal command
and arguments after the runner options, for example
`./run-in-docker.sh discover https://vinmec.com --out-file data/review-input/vinmec.txt`,
`./run-in-docker.sh crawl --seed-file data/review-input/vinmec.txt`, or
`./run-in-docker.sh triage --input-dir data/raw/web --out-dir data/review-drafts`.

Set `PIPELINE_DOCKER_GPUS=all` to enable GPUs without passing `--gpus` each time.
Use `--no-build` to run an already-built image. With a remote Docker context,
the daemon host must have the repository available at the bind-mount source path;
otherwise, run the script from a Kiri shell with the repository checked out or
mounted there.

The mobile export uses `google/embeddinggemma-2` to build 768-dimensional vectors and writes
`flutter/assets/models/knowledge_corpus.zvec.bundle` with a `.sha256` sidecar. The gzip-compressed
archive includes the embedding model ID and dimensions so Flutter can reject an index built with
incompatible vectors. Flutter bundles, verifies, and extracts these artifacts at runtime; it does
not build or seed the Zvec collection. Rebuild the bundle whenever the curated corpus or embedding
model changes; the previous E5/384 bundle is rejected by the app's metadata check.

Mobile export builds the pinned Zvec 0.8.0 writer with a 16 KiB minimum HNSW segment alignment so
the bundle opens on iOS devices with 16 KiB pages as well as 4 KiB hosts. To patch and build the
writer separately before exporting, activate the pipeline Conda environment and run this from
`data-pipeline/`:

```bash
conda activate gamatachi-data-pipeline-intel
python -m pipeline.portable_zvec
```

The command fetches the pinned Zvec source, initializes its submodules, applies
`patches/zvec-0.8.0-portable-alignment.patch`, builds it, and installs it into the active Python
environment. It is safe to rerun: the patched source and build are cached under
`.zvec-portable-build/`. The first run needs `git` and a C++ build toolchain and may take a while;
mobile export invokes the same patch/build helper automatically. The pipeline rejects generated
or packaged HNSW indexes that are not 16 KiB-aligned, and Flutter repeats that check before opening
the collection.
