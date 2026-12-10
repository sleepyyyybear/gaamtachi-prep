from __future__ import annotations

import hashlib
from pathlib import Path
from typing import List, Optional

from ..models import Document


def uuid_from(s: str) -> str:
    """Produces stable UUID matching Go backend's uuidFrom(s) bit-for-bit."""
    h = bytearray(hashlib.sha256(s.encode("utf-8")).digest()[:16])
    h[6] = (h[6] & 0x0F) | 0x50  # version 5
    h[8] = (h[8] & 0x3F) | 0x80  # RFC 4122 variant
    x = h.hex()
    return f"{x[0:8]}-{x[8:12]}-{x[12:16]}-{x[16:20]}-{x[20:32]}"


class BackendCorpusDistributor:
    """Exports standardized documents with YAML frontmatter for the backend corpus."""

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
            *(
                f"{key}: {doc.metadata[key]}"
                for key in (
                    "translation_of",
                    "translation_provider",
                    "translation_model",
                    "translation_source_checksum",
                )
                if doc.metadata.get(key)
            ),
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
