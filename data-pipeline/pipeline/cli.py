from __future__ import annotations

import argparse
import json
import logging
import sys
from pathlib import Path
from typing import List, Optional

from .collectors.books import BookCollector
from .collectors.pubmed import PubMedCollector
from .collectors.web import WebCollector
from .distributors.backend_corpus import BackendCorpusDistributor
from .distributors.mobile_zvec import MobileZvecDistributor
from .distributors.sqlite_corpus import SqliteCorpusDistributor
from .models import DocType, Document, PermissionStatus
from .processors.cleaner import ContentCleaner
from .processors.triage import TriageClassifier, TriageDecision

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger("pipeline.cli")


def cmd_crawl(args):
    seed_file = Path(args.seed_file)
    out_dir = Path(args.out_dir)
    delay = float(args.delay)

    print(f"Starting web crawl from {seed_file}...")
    seeds = json.loads(seed_file.read_text(encoding="utf-8"))
    urls = seeds if isinstance(seeds, list) else seeds.get("urls", [])

    collector = WebCollector(delay_seconds=delay)
    saved = collector.crawl_list(urls, out_dir)
    print(f"Crawled and isolated {len(saved)} raw files in {out_dir}")


def cmd_books(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)

    print(f"Processing medical books from {input_dir}...")
    manifest_file = input_dir / "manifest.json"
    manifest = json.loads(manifest_file.read_text(encoding="utf-8")) if manifest_file.exists() else {}

    collector = BookCollector()
    distributor = BackendCorpusDistributor(out_dir)

    all_docs = []
    for pdf_file in input_dir.glob("*.pdf"):
        meta = manifest.get(pdf_file.name, {
            "title": pdf_file.stem,
            "permission_status": "cleared",
            "license": "Non-commercial Medical Education",
        })
        try:
            docs = collector.process_pdf(pdf_file, meta)
            all_docs.extend(docs)
            print(f"Extracted {len(docs)} chapters from {pdf_file.name}")
        except PermissionError as pe:
            print(f"Permission rejected for {pdf_file.name}: {pe}")

    distributor.export_batch(all_docs)
    print(f"Exported {len(all_docs)} processed book chapters to {out_dir}")


def cmd_pubmed(args):
    term = args.term
    limit = int(args.limit)
    out_dir = Path(args.out_dir)

    print(f"Searching PubMed for: '{term}' (limit: {limit})...")
    collector = PubMedCollector()
    pmids = collector.search(term, retmax=limit)
    print(f"Found {len(pmids)} PMIDs. Fetching details...")

    docs = collector.fetch_details(pmids)
    distributor = BackendCorpusDistributor(out_dir)
    distributor.export_batch(docs)
    print(f"Exported {len(docs)} PubMed research articles to {out_dir}")


def cmd_triage(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)

    print(f"Triaging documents in {input_dir}...")
    classifier = TriageClassifier()
    cleaner = ContentCleaner()
    distributor = BackendCorpusDistributor(out_dir)

    accepted = []
    for raw_file in input_dir.glob("*.raw"):
        try:
            data = json.loads(raw_file.read_text(encoding="utf-8"))
            doc = Document(
                id=data.get("id", raw_file.stem),
                title=data.get("title", ""),
                source=data.get("source", ""),
                doc_type=DocType(data.get("doc_type", "education")),
                permission_status=PermissionStatus(data.get("permission_status", "cleared")),
                language=data.get("language", "vi"),
                content=cleaner.clean(data.get("content", "")),
            )
            res = classifier.classify(doc)
            if res.decision == TriageDecision.ACCEPT:
                accepted.append(doc)
            else:
                print(f"Rejected {doc.id}: {res.reason}")
        except Exception as e:
            print(f"Error parsing {raw_file.name}: {e}")

    distributor.export_batch(accepted)
    print(f"Curated and accepted {len(accepted)} documents into {out_dir}")


def cmd_export_backend(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)

    print(f"Exporting to Backend Go corpus at {out_dir}...")
    out_dir.mkdir(parents=True, exist_ok=True)
    count = 0
    for md_file in input_dir.glob("*.md"):
        content = md_file.read_text(encoding="utf-8")
        out_target = out_dir / md_file.name
        out_target.write_text(content, encoding="utf-8")
        count += 1
    print(f"Copied {count} documents to {out_dir}")


def cmd_export_mobile(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)

    print(f"Precomputing mobile knowledge base into {out_dir}...")
    distributor = MobileZvecDistributor()

    chunks = []
    for md_file in sorted(input_dir.glob("*.md")):
        content = md_file.read_text(encoding="utf-8")
        lines = content.splitlines()
        title = md_file.stem
        source = md_file.name
        doc_type = DocType.GUIDELINE

        body_lines = []
        in_fm = False
        for l in lines:
            if l.strip() == "---":
                in_fm = not in_fm
                continue
            if in_fm:
                if l.startswith("title:"):
                    title = l.split(":", 1)[1].strip()
                elif l.startswith("source:"):
                    source = l.split(":", 1)[1].strip()
                elif l.startswith("doc_type:"):
                    dt = l.split(":", 1)[1].strip().lower()
                    if dt in [e.value for e in DocType]:
                        doc_type = DocType(dt)
            else:
                body_lines.append(l)

        doc = Document(
            id=md_file.stem,
            title=title,
            source=source,
            doc_type=doc_type,
            content="\n".join(body_lines),
        )
        chunks.extend(distributor.chunk_document(doc))

    print(f"Generated {len(chunks)} chunks. Building Zvec collection...")
    distributor.build_zvec_collection(chunks, out_dir, source_dir=input_dir)
    print(f"Successfully exported mobile Zvec knowledge base to {out_dir}!")


def cmd_export_sqlite(args):
    input_dir = Path(args.input_dir)
    db_file = Path(args.db_file)

    print(f"Exporting intermediate SQLite database to {db_file}...")
    distributor = SqliteCorpusDistributor()
    docs, chunks = distributor.export_database(input_dir, db_file)
    print(f"Successfully exported {docs} documents and {chunks} chunks to {db_file}!")


def cmd_index_qdrant(args):
    db_file = Path(args.db_file)
    qdrant_url = args.qdrant_url
    collection = args.collection
    api_key = args.api_key

    print(f"Indexing {db_file} into Qdrant ({qdrant_url}, collection: {collection})...")
    distributor = SqliteCorpusDistributor()
    n = distributor.index_to_qdrant(db_file, qdrant_url=qdrant_url, collection_name=collection, api_key=api_key)
    print(f"Successfully indexed {n} chunks directly into Qdrant!")


def cmd_export_seed(args):
    input_dir = Path(args.input_dir)
    seed_dir = Path(args.seed_dir)

    print(f"Synchronizing seed documents to {seed_dir}...")
    distributor = BackendCorpusDistributor()
    count = distributor.sync_to_seed_content(input_dir, seed_dir)
    print(f"Successfully synchronized {count} starter knowledge documents to {seed_dir}!")


def cmd_export_migration(args):
    input_dir = Path(args.input_dir)
    sql_file = Path(args.sql_file)

    print(f"Generating legacy SQL seed migration at {sql_file}...")
    distributor = BackendCorpusDistributor()
    out = distributor.generate_migration_sql(input_dir, sql_file)
    print(f"Successfully generated migration SQL at {out}!")


def cmd_seed_all(args):
    input_dir = Path(args.input_dir)
    backend_corpus = Path(args.backend_corpus)
    backend_seed = Path(args.backend_seed)
    corpus_sqlite = Path(args.corpus_sqlite)
    mobile_zvec = Path(args.mobile_zvec) if args.mobile_zvec else None

    print("=== Running Unified Data Pipeline Seeder ===")

    # 1. Backend corpus-markdown
    print(f"1. Exporting backend corpus to {backend_corpus}...")
    backend_corpus.mkdir(parents=True, exist_ok=True)
    count = 0
    for md_file in sorted(input_dir.glob("*.md")):
        target = backend_corpus / md_file.name
        target.write_text(md_file.read_text(encoding="utf-8"), encoding="utf-8")
        count += 1
    print(f"   ✓ Copied {count} documents to {backend_corpus}")

    # 2. Backend internal/seed/content
    print(f"2. Syncing starter knowledge to {backend_seed}...")
    distributor = BackendCorpusDistributor(backend_corpus)
    seed_count = distributor.sync_to_seed_content(input_dir, backend_seed)
    print(f"   ✓ Synced {seed_count} seed documents to {backend_seed}")

    # 3. Intermediate SQLite Corpus
    print(f"3. Compiling intermediate SQLite corpus at {corpus_sqlite}...")
    sqlite_dist = SqliteCorpusDistributor()
    docs, chunks = sqlite_dist.export_database(input_dir, corpus_sqlite)
    print(f"   ✓ Compiled {docs} documents and {chunks} chunks at {corpus_sqlite}")

    # 4. Mobile Zvec Knowledge Corpus
    if mobile_zvec:
        print(f"4. Building mobile Zvec corpus at {mobile_zvec}...")
        mobile_dist = MobileZvecDistributor()
        mobile_dist.build_zvec_collection([], mobile_zvec, source_dir=input_dir)
        print(f"   ✓ Built mobile Zvec corpus at {mobile_zvec}")

    print("=== Data Pipeline Seeding Completed Successfully! ===")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="pipeline", description="Gaâmtachi Unified Data Pipeline CLI")
    subparsers = parser.add_subparsers(dest="command", required=True)

    # crawl
    p_crawl = subparsers.add_parser("crawl", help="Crawl health content from seed URLs")
    p_crawl.add_argument("--seed-file", "-s", required=True, help="Path to JSON file with seed URLs")
    p_crawl.add_argument("--out-dir", "-o", default="data/raw/web", help="Output directory for raw files")
    p_crawl.add_argument("--delay", default=1.0, type=float, help="Politeness delay between requests")
    p_crawl.set_defaults(func=cmd_crawl)

    # books
    p_books = subparsers.add_parser("books", help="Process medical textbooks")
    p_books.add_argument("--input-dir", "-i", required=True, help="Directory containing PDF books")
    p_books.add_argument("--out-dir", "-o", default="data/processed/books", help="Output directory")
    p_books.set_defaults(func=cmd_books)

    # pubmed
    p_pubmed = subparsers.add_parser("pubmed", help="Fetch PubMed abstracts")
    p_pubmed.add_argument("--term", "-t", required=True, help="Search term")
    p_pubmed.add_argument("--limit", "-n", default=20, type=int, help="Max results")
    p_pubmed.add_argument("--out-dir", "-o", default="data/raw/pubmed", help="Output directory")
    p_pubmed.set_defaults(func=cmd_pubmed)

    # triage
    p_triage = subparsers.add_parser("triage", help="Triage raw documents")
    p_triage.add_argument("--input-dir", "-i", required=True, help="Directory of raw files")
    p_triage.add_argument("--out-dir", "-o", default="data/curated", help="Directory for curated files")
    p_triage.set_defaults(func=cmd_triage)

    # export-backend
    p_exp_be = subparsers.add_parser("export-backend", help="Export to Go advisor corpus")
    p_exp_be.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_be.add_argument("--out-dir", "-o", default="../backend-go/corpus-markdown", help="Backend corpus dir")
    p_exp_be.set_defaults(func=cmd_export_backend)

    # export-sqlite
    p_exp_sql = subparsers.add_parser("export-sqlite", help="Export curated docs to intermediate SQLite database")
    p_exp_sql.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_sql.add_argument("--db-file", "-d", default="data/corpus.sqlite", help="Target SQLite file")
    p_exp_sql.set_defaults(func=cmd_export_sqlite)

    # index-qdrant
    p_idx_qd = subparsers.add_parser("index-qdrant", help="Index chunks from SQLite directly into Qdrant")
    p_idx_qd.add_argument("--db-file", "-d", default="data/corpus.sqlite", help="SQLite corpus file")
    p_idx_qd.add_argument("--qdrant-url", default="http://localhost:6333", help="Qdrant HTTP URL")
    p_idx_qd.add_argument("--collection", default="advisor_corpus", help="Qdrant collection name")
    p_idx_qd.add_argument("--api-key", default=None, help="Qdrant API Key (if enabled)")
    p_idx_qd.set_defaults(func=cmd_index_qdrant)

    # export-mobile
    p_exp_mob = subparsers.add_parser("export-mobile", help="Export to Flutter mobile Zvec collection")
    p_exp_mob.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_mob.add_argument("--out-dir", "-o", default="../flutter/build/models/knowledge_corpus.zvec", help="Zvec path")
    p_exp_mob.set_defaults(func=cmd_export_mobile)

    # export-seed
    p_exp_seed = subparsers.add_parser("export-seed", help="Sync curated docs into backend starter content")
    p_exp_seed.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_seed.add_argument("--seed-dir", "-s", default="../backend-go/internal/seed/content", help="Seed content dir")
    p_exp_seed.set_defaults(func=cmd_export_seed)

    # export-migration
    p_exp_mig = subparsers.add_parser("export-migration", help="Generate Goose SQL migration for corpus (legacy)")
    p_exp_mig.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_mig.add_argument("--sql-file", "-o", default="../backend-go/internal/store/migrations/0004_seed_corpus.sql", help="Target SQL file")
    p_exp_mig.set_defaults(func=cmd_export_migration)

    # seed-all
    p_seed_all = subparsers.add_parser("seed-all", help="Unified seeding: backend corpus, seed content, SQLite corpus, mobile Zvec")
    p_seed_all.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_seed_all.add_argument("--backend-corpus", default="../backend-go/corpus-markdown", help="Backend corpus dir")
    p_seed_all.add_argument("--backend-seed", default="../backend-go/internal/seed/content", help="Seed content dir")
    p_seed_all.add_argument("--corpus-sqlite", default="data/corpus.sqlite", help="Intermediate SQLite file")
    p_seed_all.add_argument("--mobile-zvec", default="../flutter/build/models/knowledge_corpus.zvec", help="Mobile Zvec corpus dir")
    p_seed_all.set_defaults(func=cmd_seed_all)

    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
