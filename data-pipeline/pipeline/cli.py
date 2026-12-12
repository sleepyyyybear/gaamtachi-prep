from __future__ import annotations

import argparse
import json
import logging
import os
import shutil
import sys
import tarfile
import tempfile
from pathlib import Path
from typing import List, Optional

from .corpus_compat import parse_document
from .collectors.books import BookCollector
from .collectors.pubmed import PubMedCollector
from .collectors.web import WebCollector
from .distributors.backend_corpus import BackendCorpusDistributor
from .distributors.mobile_zvec import MobileZvecDistributor, package_zvec_bundle
from .distributors.sqlite_corpus import SqliteCorpusDistributor
from .models import DocType, Document, PermissionStatus
from .processors.cleaner import ContentCleaner
from .processors.translation import GeminiTranslator
from .processors.triage import TriageClassifier, TriageDecision, load_raw_document, write_review_draft
from .zvec_validation import (
    assert_zvec_version_consistency,
    validate_collection_with_flutter,
)
from .portable_zvec import ensure_portable_zvec_writer

logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")
logger = logging.getLogger("pipeline.cli")


def read_seed_urls(seed_file: Path) -> List[str]:
    contents = seed_file.read_text(encoding="utf-8")
    try:
        seeds = json.loads(contents)
    except json.JSONDecodeError:
        if contents.lstrip().startswith(("[", "{")):
            raise ValueError(f"{seed_file} contains invalid JSON seed data")
        return [
            line
            for raw_line in contents.splitlines()
            if (line := raw_line.strip()) and not line.startswith("#")
        ]

    if isinstance(seeds, list):
        urls = seeds
    elif isinstance(seeds, dict):
        urls = seeds.get("urls", [])
    else:
        raise ValueError(
            f"{seed_file} must contain a JSON URL list, a JSON object with 'urls', or one URL per line"
        )
    if not isinstance(urls, list) or not all(isinstance(url, str) for url in urls):
        raise ValueError(f"{seed_file} must contain a list of URL strings")
    return [url.strip() for url in urls if url.strip()]


def _make_translator(args):
    return GeminiTranslator() if getattr(args, "translate", False) else None


def _translation_target(language: str) -> Optional[str]:
    code = language.strip().lower().replace("_", "-").split("-", 1)[0]
    if code == "en":
        return "vi"
    if code == "vi":
        return "en"
    return None


def cmd_crawl(args):
    seed_file = Path(args.seed_file)
    out_dir = Path(args.out_dir)
    urls = read_seed_urls(seed_file)

    print(f"Starting web crawl from reviewed URL list {seed_file}...")
    collector = WebCollector(delay_seconds=args.delay)
    translator = _make_translator(args)
    try:
        saved = collector.crawl_list(urls, out_dir)
        translated_count = 0
        if translator:
            raw_paths = set(saved)
            raw_paths.update(
                out_dir / collector._raw_filename(url)
                for url in urls
                if (out_dir / collector._raw_filename(url)).is_file()
            )
            for raw_file in sorted(raw_paths):
                doc = load_raw_document(raw_file)
                if doc.metadata.get("translation_of"):
                    continue
                target_language = _translation_target(doc.language)
                if not target_language:
                    continue
                translated_path = out_dir / f"{raw_file.stem}-{target_language}.raw"
                if translated_path.exists():
                    continue
                translated = translator.translate(doc)
                if translated is not None:
                    collector.save_raw(
                        translated,
                        out_dir,
                        filename=translated_path.name,
                    )
                    translated_count += 1
        print(f"Crawled and isolated {len(saved)} raw files in {out_dir}")
        if translator:
            print(f"Created {translated_count} translated raw review files")
    finally:
        if translator:
            translator.close()


def cmd_discover(args):
    out_file = Path(args.out_file)
    collector = WebCollector()
    urls = collector.discover_urls(args.site, max_urls=args.max_urls)
    out_file.parent.mkdir(parents=True, exist_ok=True)
    out_file.write_text("".join(f"{url}\n" for url in urls), encoding="utf-8")
    print(f"Discovered {len(urls)} URLs for manual review in {out_file}")


def cmd_books(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)

    print(f"Processing medical books from {input_dir}...")
    manifest_file = input_dir / "manifest.json"
    manifest = json.loads(manifest_file.read_text(encoding="utf-8")) if manifest_file.exists() else {}

    collector = BookCollector()
    distributor = BackendCorpusDistributor(out_dir)
    translator = _make_translator(args)

    all_docs = []
    try:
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

        if translator:
            all_docs.extend(translator.translate_many(all_docs))
        distributor.export_batch(all_docs)
        print(f"Exported {len(all_docs)} processed book chapters to {out_dir}")
    finally:
        if translator:
            translator.close()


def cmd_pubmed(args):
    term = args.term
    limit = int(args.limit)
    out_dir = Path(args.out_dir)

    print(f"Searching PubMed for: '{term}' (limit: {limit})...")
    translator = _make_translator(args)
    try:
        collector = PubMedCollector()
        pmids = collector.search(term, retmax=limit)
        print(f"Found {len(pmids)} PMIDs. Fetching details...")

        docs = collector.fetch_details(pmids)
        if translator:
            docs.extend(translator.translate_many(docs))
        distributor = BackendCorpusDistributor(out_dir)
        distributor.export_batch(docs)
        print(f"Exported {len(docs)} PubMed research articles to {out_dir}")
    finally:
        if translator:
            translator.close()


def cmd_triage(args):
    input_dir = Path(args.input_dir)
    out_dir = Path(args.out_dir)
    resolved_input = input_dir.resolve()
    resolved_output = out_dir.resolve()
    if (
        resolved_input == resolved_output
        or resolved_input in resolved_output.parents
        or resolved_output in resolved_input.parents
    ):
        raise ValueError("triage review drafts must be written to a directory separate from the raw input")

    print(f"Triaging documents in {input_dir}...")
    classifier = TriageClassifier(bert_threshold=getattr(args, "bert_threshold", None))
    cleaner = ContentCleaner()
    out_dir.mkdir(parents=True, exist_ok=True)
    draft_count = 0
    unapproved_count = 0
    existing_draft_count = 0
    for raw_file in sorted(input_dir.glob("*.raw")):
        try:
            doc = load_raw_document(raw_file)
            result = classifier.classify(doc)
            if result.decision == TriageDecision.ACCEPT:
                cleaned = cleaner.clean(doc.content)
                draft_path = write_review_draft(raw_file, doc, cleaned, out_dir)
                if draft_path:
                    draft_count += 1
                    print(f"Review draft: {draft_path.name} (permission and clinical review required)")
                else:
                    existing_draft_count += 1
            else:
                unapproved_count += 1
                print(f"Not approved {doc.id}: {result.reason}")
        except Exception as e:
            unapproved_count += 1
            print(f"Error parsing {raw_file.name}: {e}")

    print(f"Dual-BERT threshold: {classifier.bert_threshold:.2f}")
    print(
        f"Wrote {draft_count} review drafts to {out_dir}; "
        f"{unapproved_count} documents remain unapproved and {existing_draft_count} existing drafts were preserved."
    )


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
    bundle_path = Path(args.out_file)
    pipeline_root = Path(__file__).resolve().parents[1]
    flutter_root = pipeline_root.parent / "flutter"
    ensure_portable_zvec_writer(pipeline_root)
    zvec_version = assert_zvec_version_consistency(pipeline_root, flutter_root)

    print(f"Precomputing mobile knowledge base into {bundle_path}...")
    distributor = MobileZvecDistributor()

    chunks = []
    for md_file in sorted(input_dir.glob("*.md")):
        content = md_file.read_text(encoding="utf-8")
        lines = content.splitlines()
        title = md_file.stem
        source = md_file.name
        doc_type = DocType.GUIDELINE
        category = "general"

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
                elif l.startswith("category:"):
                    category = l.split(":", 1)[1].strip()
            else:
                body_lines.append(l)

        doc = Document(
            id=md_file.stem,
            title=title,
            source=source,
            doc_type=doc_type,
            content="\n".join(body_lines),
            metadata={"category": category},
        )
        chunks.extend(distributor.chunk_document(doc))

    if not chunks:
        raise ValueError(f"No usable chunks were found in {input_dir}")

    bundle_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="mobile_zvec_", dir=bundle_path.parent) as temp_dir:
        collection_dir = Path(temp_dir) / "knowledge_corpus.zvec"
        print(f"Generated {len(chunks)} chunks. Building EmbeddingGemma 2/Zvec collection...")
        distributor.build_zvec_collection(chunks, collection_dir)
        package_zvec_bundle(collection_dir, bundle_path)
        extracted_bundle = Path(temp_dir) / "bundle-validation"
        with tarfile.open(bundle_path, "r:gz") as archive:
            archive.extractall(extracted_bundle, filter="data")
        bundled_collection = extracted_bundle / "knowledge_corpus.zvec"
        if not bundled_collection.is_dir():
            raise RuntimeError("Packaged mobile bundle has no Zvec collection directory")
        if os.environ.get("PIPELINE_SKIP_FLUTTER_ZVEC_CHECK") == "1":
            print("Deferring Flutter Zvec validation to the run wrapper.")
        else:
            validate_collection_with_flutter(
                bundled_collection,
                flutter_root,
                zvec_version,
            )
    print(f"Successfully exported mobile Zvec bundle to {bundle_path}!")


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


def _seed_all_exports(args, input_dir: Path):
    backend_corpus = Path(args.backend_corpus)
    corpus_sqlite = Path(args.corpus_sqlite)
    mobile_zvec = Path(args.mobile_zvec) if args.mobile_zvec else None

    print("=== Running Unified Data Pipeline Exports ===")

    # 1. Backend corpus-markdown
    print(f"1. Exporting backend corpus to {backend_corpus}...")
    backend_corpus.mkdir(parents=True, exist_ok=True)
    count = 0
    for md_file in sorted(input_dir.glob("*.md")):
        target = backend_corpus / md_file.name
        target.write_text(md_file.read_text(encoding="utf-8"), encoding="utf-8")
        count += 1
    print(f"   ✓ Copied {count} documents to {backend_corpus}")

    # 2. Intermediate SQLite Corpus
    print(f"2. Compiling intermediate SQLite corpus at {corpus_sqlite}...")
    sqlite_dist = SqliteCorpusDistributor()
    docs, chunks = sqlite_dist.export_database(input_dir, corpus_sqlite)
    print(f"   ✓ Compiled {docs} documents and {chunks} chunks at {corpus_sqlite}")

    # 3. Mobile Zvec Knowledge Corpus
    if mobile_zvec:
        print(f"3. Building mobile Zvec bundle at {mobile_zvec}...")
        mobile_args = argparse.Namespace(input_dir=str(input_dir), out_file=str(mobile_zvec))
        cmd_export_mobile(mobile_args)
        print(f"   ✓ Built mobile Zvec bundle at {mobile_zvec}")

    print("=== Data Pipeline Exports Completed Successfully! ===")


def _curated_document(markdown_file: Path) -> Document:
    parsed = parse_document(markdown_file.read_text(encoding="utf-8"), markdown_file.name)
    return Document(
        id=markdown_file.stem,
        title=parsed.title,
        source=parsed.source or markdown_file.name,
        doc_type=DocType(parsed.doc_type),
        license=parsed.license or "Unknown",
        permission_status=PermissionStatus(
            parsed.permission_status.strip("\"'") or PermissionStatus.CLEARED.value
        ),
        language=parsed.language,
        content=parsed.body,
    )


def _has_language_sibling(markdown_file: Path, target_language: str, input_dir: Path) -> bool:
    stem = markdown_file.stem
    for suffix in ("-en", "-vi", "_en", "_vi"):
        if stem.endswith(suffix):
            base = stem[:-3]
            siblings = (
                input_dir / f"{base}-{target_language}.md",
                input_dir / f"{base}_{target_language}.md",
            )
            return any(
                path.is_file()
                and parse_document(
                    path.read_text(encoding="utf-8"), path.name
                ).language == target_language
                for path in siblings
            )
    return False


def _write_translated_markdown(
    source_file: Path,
    translated: Document,
    output_file: Path,
) -> None:
    lines = source_file.read_text(encoding="utf-8").splitlines()
    closing_line = next(
        (index for index, line in enumerate(lines[1:], 1) if line.strip() == "---"),
        None,
    )
    if not lines or lines[0].strip() != "---" or closing_line is None:
        raise ValueError(f"{source_file.name}: expected Markdown YAML frontmatter")

    translated_title = translated.title.replace(":", " -").replace("\n", " ").strip()
    frontmatter = []
    for line in lines[1:closing_line]:
        key, separator, _value = line.partition(":")
        normalized_key = key.strip().lower()
        if normalized_key in {
            "translation_of",
            "translation_provider",
            "translation_model",
            "translation_source_checksum",
        }:
            continue
        if separator and normalized_key == "title":
            frontmatter.append(f"title: {translated_title}")
        elif separator and normalized_key == "language":
            frontmatter.append(f"language: {translated.language}")
        else:
            frontmatter.append(line)
    frontmatter.extend(
        (
            f"translation_of: {source_file.stem}",
            "translation_provider: google-ai-studio",
            f"translation_model: {translated.metadata['translation_model']}",
            f"translation_source_checksum: {translated.metadata['translation_source_checksum']}",
        )
    )
    body = translated.content.strip()
    output_file.parent.mkdir(parents=True, exist_ok=True)
    output_file.write_text(
        "---\n" + "\n".join(frontmatter) + "\n---\n\n" + body + "\n",
        encoding="utf-8",
    )


def _translation_is_current(
    translation_file: Path,
    source_document: Document,
    model: str,
) -> bool:
    lines = translation_file.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].strip() != "---":
        return False
    metadata = {}
    for line in lines[1:]:
        if line.strip() == "---":
            break
        key, separator, value = line.partition(":")
        if separator:
            metadata[key.strip().lower()] = value.strip()
    return (
        metadata.get("translation_of") == source_document.id
        and metadata.get("translation_model") == model
        and metadata.get("translation_source_checksum")
        == GeminiTranslator.source_checksum(source_document)
    )


def _translate_curated_documents(
    input_dir: Path,
    translation_dir: Path,
    translator: GeminiTranslator,
) -> List[Path]:
    resolved_input = input_dir.resolve()
    resolved_translation = translation_dir.resolve()
    if (
        resolved_input == resolved_translation
        or resolved_input in resolved_translation.parents
        or resolved_translation in resolved_input.parents
    ):
        raise ValueError("translation output must be separate from the curated input directory")

    translated_files = []
    for markdown_file in sorted(input_dir.glob("*.md")):
        document = _curated_document(markdown_file)
        target_language = _translation_target(document.language)
        if not target_language or _has_language_sibling(markdown_file, target_language, input_dir):
            continue
        translated_file = translation_dir / f"{markdown_file.stem}-{target_language}.md"
        if translated_file.is_file() and _translation_is_current(
            translated_file, document, translator.model
        ):
            translated_files.append(translated_file)
            continue
        translated = translator.translate(document)
        if translated is None:
            continue
        _write_translated_markdown(markdown_file, translated, translated_file)
        translated_files.append(translated_file)
    return translated_files


def cmd_seed_all(args):
    input_dir = Path(args.input_dir)
    translator = _make_translator(args)
    if not translator:
        _seed_all_exports(args, input_dir)
        return

    try:
        translation_dir = Path(getattr(args, "translation_dir", "data/translations"))
        translated_files = _translate_curated_documents(input_dir, translation_dir, translator)
        with tempfile.TemporaryDirectory(prefix="seed_all_translations_") as temp_dir:
            export_input = Path(temp_dir)
            for markdown_file in sorted(input_dir.glob("*.md")):
                shutil.copy2(markdown_file, export_input / markdown_file.name)
            for translated_file in translated_files:
                shutil.copy2(translated_file, export_input / translated_file.name)
            _seed_all_exports(args, export_input)
    finally:
        translator.close()


def cmd_backend_sync(args):
    from .backend_sync import run_backend_sync

    result = run_backend_sync(Path(args.input_dir), force_reembed=args.force_reembed)
    print(
        f"Backend sync finished: schema {result.schema_action}; "
        f"{result.documents_loaded}/{result.documents_total} documents loaded"
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="pipeline", description="Gaâmtachi Unified Data Pipeline CLI")
    subparsers = parser.add_subparsers(dest="command", required=True)

    # discover
    p_discover = subparsers.add_parser("discover", help="List sitemap URLs for human review")
    p_discover.add_argument("site", help="HTTP(S) site address to inspect")
    p_discover.add_argument("--out-file", "-o", required=True, help="Text file for the reviewable URL list")
    p_discover.add_argument(
        "--max-urls",
        type=int,
        default=None,
        help="Maximum URLs (default: CRAWL_MAX_URLS or 500)",
    )
    p_discover.set_defaults(func=cmd_discover)

    # crawl
    p_crawl = subparsers.add_parser("crawl", help="Crawl health content from seed URLs")
    p_crawl.add_argument(
        "--seed-file",
        "-s",
        required=True,
        help="Reviewed URL text list or legacy JSON seed list",
    )
    p_crawl.add_argument("--out-dir", "-o", default="data/raw/web", help="Output directory for raw files")
    p_crawl.add_argument("--delay", default=None, type=float, help="Override CRAWL_DELAY (seconds)")
    p_crawl.add_argument(
        "--translate",
        action="store_true",
        help="Create an English/Vietnamese counterpart for each crawled article",
    )
    p_crawl.set_defaults(func=cmd_crawl)

    # books
    p_books = subparsers.add_parser("books", help="Process medical textbooks")
    p_books.add_argument("--input-dir", "-i", required=True, help="Directory containing PDF books")
    p_books.add_argument("--out-dir", "-o", default="data/processed/books", help="Output directory")
    p_books.add_argument(
        "--translate",
        action="store_true",
        help="Create an English/Vietnamese counterpart for each extracted chapter",
    )
    p_books.set_defaults(func=cmd_books)

    # pubmed
    p_pubmed = subparsers.add_parser("pubmed", help="Fetch PubMed abstracts")
    p_pubmed.add_argument("--term", "-t", required=True, help="Search term")
    p_pubmed.add_argument("--limit", "-n", default=20, type=int, help="Max results")
    p_pubmed.add_argument("--out-dir", "-o", default="data/raw/pubmed", help="Output directory")
    p_pubmed.add_argument(
        "--translate",
        action="store_true",
        help="Create Vietnamese counterparts for the English PubMed articles",
    )
    p_pubmed.set_defaults(func=cmd_pubmed)

    # triage
    p_triage = subparsers.add_parser("triage", help="Triage raw documents")
    p_triage.add_argument("--input-dir", "-i", required=True, help="Directory of raw files")
    p_triage.add_argument("--out-dir", "-o", default="data/review-drafts", help="Directory for review-only drafts")
    p_triage.add_argument(
        "--bert-threshold",
        type=float,
        default=None,
        help="Dual-BERT approval threshold (default: TRIAGE_BERT_THRESHOLD or 0.48)",
    )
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
    p_idx_qd.add_argument("--collection", default="knowledge_base", help="Qdrant collection name")
    p_idx_qd.add_argument("--api-key", default=None, help="Qdrant API Key (if enabled)")
    p_idx_qd.set_defaults(func=cmd_index_qdrant)

    # export-mobile
    p_exp_mob = subparsers.add_parser("export-mobile", help="Build the Flutter mobile Zvec asset bundle")
    p_exp_mob.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_exp_mob.add_argument(
        "--out-file",
        "--out-dir",
        "-o",
        dest="out_file",
        default="../flutter/assets/models/knowledge_corpus.zvec.bundle",
        help="Output gzip-compressed Zvec bundle consumed by the Flutter app",
    )
    p_exp_mob.set_defaults(func=cmd_export_mobile)

    # seed-all
    p_seed_all = subparsers.add_parser("seed-all", help="Export curated documents to backend, SQLite, and mobile outputs")
    p_seed_all.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_seed_all.add_argument("--backend-corpus", default="../backend-go/corpus-markdown", help="Backend corpus dir")
    p_seed_all.add_argument("--corpus-sqlite", default="data/corpus.sqlite", help="Intermediate SQLite file")
    p_seed_all.add_argument(
        "--mobile-zvec",
        default="../flutter/assets/models/knowledge_corpus.zvec.bundle",
        help="Mobile Zvec bundle consumed by the Flutter app",
    )
    p_seed_all.add_argument(
        "--translate",
        action="store_true",
        help="Create and export missing English/Vietnamese counterparts using Google AI Studio",
    )
    p_seed_all.add_argument(
        "--translation-dir",
        default="data/translations",
        help="Output directory for translated Markdown files generated by seed-all",
    )
    p_seed_all.set_defaults(func=cmd_seed_all)

    # backend-sync
    p_backend_sync = subparsers.add_parser(
        "backend-sync",
        help="Provision and migrate MySQL, then sync curated corpus documents",
    )
    p_backend_sync.add_argument("--input-dir", "-i", default="data/curated", help="Curated directory")
    p_backend_sync.add_argument(
        "--force-reembed",
        action="store_true",
        help="Re-embed and replace documents even when their source checksum is unchanged",
    )
    p_backend_sync.set_defaults(func=cmd_backend_sync)

    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
