# Gaâmtachi Data Pipeline

Centralized data processing module for **Gaâmtachi**, operating as an outer peer service to `flutter/` and `backend-go/`.

## Architecture & Flow

```
[Raw Sources]
  ├── Web Crawls (HTML / Markdown .raw)
  ├── Medical Books (PDF / EPUB - Cleared Tier A/B)
  └── PubMed E-utilities (API Cache / JSON)
         │
         ▼
[Pipeline Processors]
  ├── Noise Cleaner (Strips CTAs, navigation, empty links)
  ├── Structural & Link-Density Gate
  ├── Medical Lexicon Scorer
  └── Dual-BERT Triage (PhoBERT for vi, PubMedBERT for en)
         │
         ▼
[Corpus Distributors]
  ├── Backend Distributor (Markdown + YAML frontmatter for Go Advisor / Qdrant)
  └── Mobile Distributor (knowledge_corpus.zvec with HNSW + BM25 FTS for Flutter)
```

## CLI Commands

```bash
# Web crawling with polite pacing and .raw isolation
python3 -m pipeline.cli crawl --seed-file data/seeds.json --out-dir data/raw/web

# Ingest and convert medical books (cleared only)
python3 -m pipeline.cli books --input-dir data/raw/books --out-dir data/processed/books

# Fetch / Cache PubMed articles
python3 -m pipeline.cli pubmed --term "HIV PrEP adherence" --out-dir data/raw/pubmed

# Triage documents
python3 -m pipeline.cli triage --input-dir data/raw/web --out-dir data/curated

# Export to Backend Go corpus
python3 -m pipeline.cli export-backend --input-dir data/curated --out-dir ../backend-go/corpus-markdown

# Export to Flutter Mobile Zvec DB
python3 -m pipeline.cli export-mobile --input-dir data/curated --out-dir ../flutter/build/models/knowledge_corpus.zvec
```
