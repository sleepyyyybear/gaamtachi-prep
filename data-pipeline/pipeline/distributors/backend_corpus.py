from __future__ import annotations

import hashlib
import logging
import re
from pathlib import Path
from typing import List, Optional

from ..models import DocType, Document, PermissionStatus

logger = logging.getLogger(__name__)


def uuid_from(s: str) -> str:
    """Produces stable UUID matching Go backend's uuidFrom(s) bit-for-bit."""
    h = bytearray(hashlib.sha256(s.encode("utf-8")).digest()[:16])
    h[6] = (h[6] & 0x0F) | 0x50  # version 5
    h[8] = (h[8] & 0x3F) | 0x80  # RFC 4122 variant
    x = h.hex()
    return f"{x[0:8]}-{x[8:12]}-{x[12:16]}-{x[16:20]}-{x[20:32]}"


class BackendCorpusDistributor:
    """Exports standardized documents with YAML frontmatter for Go advisor RAG ingestion,

    seeds internal starter knowledge, and generates SQL migrations.
    """

    def __init__(self, out_dir: Optional[Path] = None):
        self.out_dir = out_dir
        if self.out_dir:
            self.out_dir.mkdir(parents=True, exist_ok=True)

    def export_document(self, doc: Document) -> Path:
        if not self.out_dir:
            raise ValueError("out_dir must be configured to export document")
        out_file = self.out_dir / f"{doc.id}.md"

        frontmatter = [
            "---",
            f"id: {doc.id}",
            f"title: {doc.title.replace(':', ' -')}",
            f"source: {doc.source}",
            f"doc_type: {doc.doc_type.value}",
            f"license: {doc.license}",
            f"permission_status: {doc.permission_status.value}",
            f"language: {doc.language}",
            "---",
            "",
            doc.content.strip(),
            "",
        ]

        out_file.write_text("\n".join(frontmatter), encoding="utf-8")
        return out_file

    def export_batch(self, docs: List[Document]) -> List[Path]:
        saved = []
        for doc in docs:
            p = self.export_document(doc)
            saved.append(p)
        return saved

    def sync_to_seed_content(self, input_dir: Path, seed_dir: Path) -> int:
        """Synchronizes curated documents from pipeline into backend-go/internal/seed/content/."""
        seed_dir.mkdir(parents=True, exist_ok=True)
        count = 0
        for md_file in sorted(input_dir.glob("*.md")):
            content = md_file.read_text(encoding="utf-8")
            target = seed_dir / md_file.name
            target.write_text(content, encoding="utf-8")
            count += 1
        logger.info("Synchronized %d seed documents to %s", count, seed_dir)
        return count

    def generate_migration_sql(self, input_dir: Path, sql_file: Path) -> Path:
        """Generates Goose SQL migration to pre-populate MySQL corpus_documents and corpus_chunks."""
        sql_file.parent.mkdir(parents=True, exist_ok=True)

        lines = [
            "-- +goose Up",
            "-- SQL Seed migration generated automatically by data-pipeline.",
            "-- Pre-populates corpus_documents and corpus_chunks for initial deployment.",
            "",
        ]

        doc_inserts = []
        chunk_inserts = []

        for md_file in sorted(input_dir.glob("*.md")):
            content = md_file.read_text(encoding="utf-8")
            parsed = self._parse_file(md_file.name, content)
            doc_id = uuid_from(f"{parsed['title']}|{parsed['version']}|{parsed['language']}")
            checksum = hashlib.sha256(content.encode("utf-8")).hexdigest()

            # Escape single quotes and backslashes for SQL
            escaped_title = parsed["title"].replace("'", "''")
            escaped_source = parsed["source"].replace("'", "''")

            doc_inserts.append(
                f"('{doc_id}', '{escaped_title}', '{parsed['version']}', '{parsed['language']}', '{escaped_source}', '{checksum}', CURRENT_TIMESTAMP(6), '{parsed['doc_type'].value}', '{parsed['license']}')"
            )

            # Chunk document matching backend Go corpus chunking
            chunks = self._chunk_body(parsed["content"])
            for idx, chunk_text in enumerate(chunks):
                chunk_id = uuid_from(f"{doc_id}#{idx}")
                escaped_content = chunk_text.replace("\\", "\\\\").replace("'", "''")
                chunk_inserts.append(
                    f"('{chunk_id}', '{doc_id}', {idx}, '{escaped_content}')"
                )

        if doc_inserts:
            lines.append("INSERT INTO corpus_documents (id, title, version, language, source, checksum, updated_at, doc_type, license)")
            lines.append("VALUES\n  " + ",\n  ".join(doc_inserts))
            lines.append("ON DUPLICATE KEY UPDATE source=VALUES(source), checksum=VALUES(checksum), doc_type=VALUES(doc_type), license=VALUES(license);\n")

        if chunk_inserts:
            lines.append("INSERT INTO corpus_chunks (id, document_id, idx, content)")
            lines.append("VALUES\n  " + ",\n  ".join(chunk_inserts))
            lines.append("ON DUPLICATE KEY UPDATE content=VALUES(content);\n")

        lines.extend([
            "-- +goose Down",
            "-- Removes initial seeded corpus documents.",
            "DELETE FROM corpus_documents WHERE version = 'seed-1';",
            "",
        ])

        sql_file.write_text("\n".join(lines), encoding="utf-8")
        logger.info("Generated migration SQL with %d documents and %d chunks at %s", len(doc_inserts), len(chunk_inserts), sql_file)
        return sql_file

    def _chunk_body(self, body: str, max_runes: int = 900) -> List[str]:
        """Packs paragraphs into chunks up to max_runes, matching backend Go corpus.Chunks."""
        paras = [re.sub(r"\s+", " ", p).strip() for p in body.split("\n\n") if p.strip()]
        chunks = []
        cur = []
        cur_len = 0

        for p in paras:
            p_len = len(p)
            if cur and (cur_len + 1 + p_len > max_runes):
                chunks.append(" ".join(cur))
                cur = []
                cur_len = 0
            cur.append(p)
            cur_len += p_len + (1 if cur_len > 0 else 0)

        if cur:
            chunks.append(" ".join(cur))

        return chunks or [body.strip()]

    def _parse_file(self, filename: str, content: str) -> dict:
        title = filename.replace(".md", "").replace("-", " ").title()
        source = filename
        doc_type = DocType.GUIDELINE
        language = "vi"
        license_str = "Public Health / Open Access"
        version = "seed-1"

        body_lines = []
        in_fm = False
        for line in content.splitlines():
            trimmed = line.strip()
            if trimmed == "---":
                in_fm = not in_fm
                continue
            if in_fm:
                if trimmed.startswith("title:"):
                    title = trimmed.split(":", 1)[1].strip()
                elif trimmed.startswith("source:"):
                    source = trimmed.split(":", 1)[1].strip()
                elif trimmed.startswith("version:"):
                    version = trimmed.split(":", 1)[1].strip()
                elif trimmed.startswith("language:"):
                    language = trimmed.split(":", 1)[1].strip()
                elif trimmed.startswith("license:"):
                    license_str = trimmed.split(":", 1)[1].strip()
                elif trimmed.startswith("doc_type:"):
                    dt = trimmed.split(":", 1)[1].strip().lower()
                    if dt in [e.value for e in DocType]:
                        doc_type = DocType(dt)
            else:
                body_lines.append(line)

        return {
            "id": re.sub(r"[^a-zA-Z0-9_-]", "_", filename.replace(".md", "")),
            "title": title,
            "version": version,
            "source": source,
            "doc_type": doc_type,
            "license": license_str,
            "language": language,
            "content": "\n".join(body_lines).strip(),
        }

