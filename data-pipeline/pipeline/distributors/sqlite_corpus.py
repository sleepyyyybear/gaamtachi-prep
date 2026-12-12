from __future__ import annotations

import hashlib
import json
import logging
import re
import sqlite3
import unicodedata
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from ..models import Chunk, DocType, Document, PermissionStatus
from .backend_corpus import uuid_from

logger = logging.getLogger(__name__)

K1 = 1.2

# Vietnamese diacritic folding map matching backend-go/internal/sparse/sparse.go
VI_FOLD_GROUPS = {
    "a": "àáạảãâầấậẩẫăằắặẳẵ",
    "e": "èéẹẻẽêềếệểễ",
    "i": "ìíịỉĩ",
    "o": "òóọỏõôồốộổỗơờớợởỡ",
    "u": "ùúụủũưừứựửữ",
    "y": "ỳýỵỷỹ",
    "d": "đ",
}

FOLD_MAP = {ord(c): ord(base) for base, chars in VI_FOLD_GROUPS.items() for c in chars}


def fold_vietnamese(s: str) -> str:
    """Lower-cases and strips Vietnamese accents and combining marks."""
    lowered = s.lower()
    # Normalize combining marks
    normalized = unicodedata.normalize("NFD", lowered)
    stripped = "".join(c for c in normalized if unicodedata.category(c) != "Mn")
    return stripped.translate(FOLD_MAP)


def tokenize_sparse(s: str) -> List[str]:
    """Tokenizes text for BM25 sparse vector computation."""
    folded = fold_vietnamese(s)
    words = re.findall(r"[\w]+", folded)
    out = []
    for w in words:
        if len(w) == 1 and not w.isdigit():
            continue
        out.append(w)
    return out


def fnv1a_32(s: str) -> int:
    """32-bit FNV-1a hash matching Go's hash/fnv."""
    h = 2166136261
    for b in s.encode("utf-8"):
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def compute_sparse_vector(text: str) -> Tuple[List[int], List[float]]:
    """Encodes stored passage into Qdrant sparse vector (indices, values)."""
    tokens = tokenize_sparse(text)
    counts: Dict[int, float] = {}
    for i, t in enumerate(tokens):
        h = fnv1a_32(t)
        counts[h] = counts.get(h, 0.0) + 1.0
        if i + 1 < len(tokens):
            h_bi = fnv1a_32(f"{t}_{tokens[i+1]}")
            counts[h_bi] = counts.get(h_bi, 0.0) + 1.0

    sorted_indices = sorted(counts.keys())
    values = []
    for idx in sorted_indices:
        tf = counts[idx]
        val = tf * (K1 + 1.0) / (tf + K1)
        values.append(round(float(val), 5))

    return sorted_indices, values


class SqliteCorpusDistributor:
    """Compiles curated multi-source documents into a single portable SQLite database,

    and streams points directly to Qdrant without MySQL intermediate storage.
    """

    def __init__(self, db_path: Optional[Path] = None):
        self.db_path = db_path

    def init_db(self, db_path: Path) -> sqlite3.Connection:
        db_path.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(db_path))
        with conn:
            conn.execute("""
                CREATE TABLE IF NOT EXISTS documents (
                    id TEXT PRIMARY KEY,
                    title TEXT NOT NULL,
                    version TEXT NOT NULL,
                    language TEXT NOT NULL,
                    source TEXT NOT NULL,
                    doc_type TEXT NOT NULL,
                    license TEXT NOT NULL,
                    checksum TEXT NOT NULL,
                    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                    metadata_json TEXT,
                    content TEXT NOT NULL
                );
            """)
            conn.execute("""
                CREATE TABLE IF NOT EXISTS chunks (
                    id TEXT PRIMARY KEY,
                    document_id TEXT NOT NULL,
                    chunk_index INTEGER NOT NULL,
                    heading TEXT NOT NULL,
                    content TEXT NOT NULL,
                    token_count INTEGER,
                    FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
                );
            """)
            conn.execute("CREATE INDEX IF NOT EXISTS idx_chunks_doc ON chunks(document_id);")
        return conn

    def export_database(self, input_dir: Path, db_path: Path) -> Tuple[int, int]:
        """Reads curated Markdown files and writes documents + chunks to SQLite."""
        conn = self.init_db(db_path)
        doc_count = 0
        chunk_count = 0

        with conn:
            for md_file in sorted(input_dir.glob("*.md")):
                raw_text = md_file.read_text(encoding="utf-8")
                parsed = self._parse_file(md_file.name, raw_text)
                doc_id = uuid_from(f"{parsed['title']}|{parsed['version']}|{parsed['language']}")
                checksum = hashlib.sha256(raw_text.encode("utf-8")).hexdigest()

                conn.execute(
                    """
                    INSERT INTO documents (id, title, version, language, source, doc_type, license, checksum, metadata_json, content)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        source=excluded.source,
                        checksum=excluded.checksum,
                        doc_type=excluded.doc_type,
                        license=excluded.license,
                        content=excluded.content,
                        metadata_json=excluded.metadata_json;
                    """,
                    (
                        doc_id,
                        parsed["title"],
                        parsed["version"],
                        parsed["language"],
                        parsed["source"],
                        parsed["doc_type"].value,
                        parsed["license"],
                        checksum,
                        json.dumps(parsed.get("metadata", {})),
                        parsed["content"],
                    ),
                )
                doc_count += 1

                # Clean old chunks
                conn.execute("DELETE FROM chunks WHERE document_id = ?;", (doc_id,))

                # Chunk and insert
                chunks = self._chunk_body(parsed["content"], parsed["title"])
                for idx, (heading, text) in enumerate(chunks):
                    chunk_id = uuid_from(f"{doc_id}#{idx}")
                    token_count = len(text.split())
                    conn.execute(
                        """
                        INSERT INTO chunks (id, document_id, chunk_index, heading, content, token_count)
                        VALUES (?, ?, ?, ?, ?, ?);
                        """,
                        (chunk_id, doc_id, idx, heading, text, token_count),
                    )
                    chunk_count += 1

        logger.info("Exported %d documents and %d chunks to %s", doc_count, chunk_count, db_path)
        conn.close()
        return doc_count, chunk_count

    def index_to_qdrant(
        self,
        db_path: Path,
        qdrant_url: str = "http://localhost:6333",
        collection_name: str = "knowledge_base",
        api_key: Optional[str] = None,
        batch_size: int = 32,
    ) -> int:
        """Streams chunks from SQLite, generates dense + sparse vectors, and upserts into Qdrant."""
        import urllib.request

        conn = sqlite3.connect(str(db_path))
        conn.row_factory = sqlite3.Row
        cur = conn.cursor()

        cur.execute("""
            SELECT c.id AS chunk_id, c.document_id, c.chunk_index, c.heading, c.content,
                   d.title, d.version, d.language, d.doc_type
            FROM chunks c
            JOIN documents d ON c.document_id = d.id
            ORDER BY c.document_id, c.chunk_index;
        """)
        rows = cur.fetchall()
        total_chunks = len(rows)
        logger.info("Indexing %d chunks from %s into Qdrant (%s)...", total_chunks, db_path, collection_name)

        # Embedding generator
        from .mobile_zvec import MobileZvecDistributor, format_embedding_document
        mobile_dist = MobileZvecDistributor()

        points_indexed = 0
        for i in range(0, total_chunks, batch_size):
            batch = rows[i : i + batch_size]
            passages = [
                format_embedding_document(r["title"], r["heading"], r["content"])
                for r in batch
            ]
            dense_vectors = mobile_dist.embed_texts(passages, batch_size=batch_size)

            qdrant_points = []
            for r, dense in zip(batch, dense_vectors):
                sp_indices, sp_values = compute_sparse_vector(f"{r['title']} {r['content']}")
                qdrant_points.append({
                    "id": r["chunk_id"],
                    "vector": {
                        "dense": dense,
                        "sparse": {
                            "indices": sp_indices,
                            "values": sp_values,
                        },
                    },
                    "payload": {
                        "document_id": r["document_id"],
                        "title": r["title"],
                        "version": r["version"],
                        "language": r["language"],
                        "text": r["content"],
                        "doc_type": r["doc_type"],
                    },
                })

            req_url = f"{qdrant_url.rstrip('/')}/collections/{collection_name}/points?wait=true"
            data = json.dumps({"points": qdrant_points}).encode("utf-8")
            req = urllib.request.Request(req_url, data=data, method="PUT", headers={"Content-Type": "application/json"})
            if api_key:
                req.add_header("api-key", api_key)

            try:
                with urllib.request.urlopen(req, timeout=30) as resp:
                    if resp.status not in (200, 201):
                        raise RuntimeError(f"Qdrant returned HTTP {resp.status}")
                points_indexed += len(qdrant_points)
                logger.info("Upserted %d/%d chunks to Qdrant", points_indexed, total_chunks)
            except Exception as e:
                logger.error("Failed to upsert batch to Qdrant: %s", e)
                raise

        conn.close()
        return points_indexed

    def _chunk_body(self, body: str, title: str, max_chars: int = 1500) -> List[Tuple[str, str]]:
        lines = body.splitlines()
        chunks = []
        current_heading = title
        current_paras = []
        current_len = 0

        for line in lines:
            line_str = line.strip()
            if line_str.startswith("#"):
                if current_paras:
                    text_block = "\n\n".join(current_paras).strip()
                    if len(text_block) > 20:
                        chunks.append((current_heading, text_block))
                    current_paras = []
                    current_len = 0
                current_heading = line_str.lstrip("#").strip()
            elif line_str:
                current_paras.append(line_str)
                current_len += len(line_str)
                if current_len >= max_chars:
                    text_block = "\n\n".join(current_paras).strip()
                    if len(text_block) > 20:
                        chunks.append((current_heading, text_block))
                    current_paras = [current_paras[-1]] if len(current_paras) > 1 else []
                    current_len = sum(len(p) for p in current_paras)

        if current_paras:
            text_block = "\n\n".join(current_paras).strip()
            if len(text_block) > 20:
                chunks.append((current_heading, text_block))

        return chunks or [(title, body.strip())]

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
            "title": title,
            "version": version,
            "source": source,
            "doc_type": doc_type,
            "license": license_str,
            "language": language,
            "content": "\n".join(body_lines).strip(),
            "metadata": {},
        }
