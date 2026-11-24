from __future__ import annotations

import logging
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from ..models import DocType, Document, PermissionStatus

logger = logging.getLogger(__name__)

# Patterns that indicate dose tables, titration protocols, or index sections that must be stripped
DOSE_TABLE_PATTERNS = [
    re.compile(r"^\s*\|.*(?:dose|dosage|liều dùng|mg/kg|uống|tiêm|iv|im|bid|tid|qd).*\|", re.IGNORECASE | re.MULTILINE),
    re.compile(r"(?:liều khởi đầu|starting dose|maintenance dose|liều duy trì|titration schedule|phác đồ liều).{0,50}(?:\d+\s*(?:mg|mcg|ml|viên))", re.IGNORECASE),
    re.compile(r"^\s*\|?\s*(?:thuốc|drug|medication)\s*\|.*(?:liều|dose)\s*\|", re.IGNORECASE | re.MULTILINE),
]

BOILERPLATE_SECTION_PATTERNS = [
    re.compile(r"^(?:table of contents|mục lục|index|chỉ mục|acknowledgements|lời cảm ơn|preface|lời nói đầu)\b.*", re.IGNORECASE | re.MULTILINE),
    re.compile(r"^copyright\s+©.*", re.IGNORECASE | re.MULTILINE),
    re.compile(r"^all rights reserved.*", re.IGNORECASE | re.MULTILINE),
]


class BookCollector:
    """Ingests medical textbooks (PDF / EPUB), enforces copyright clearance,

    strips dangerous dose tables / boilerplate, and splits chapters into clean documents.
    """

    def __init__(self, max_chapter_chars: int = 12000, chunk_overlap_chars: int = 400):
        self.max_chapter_chars = max_chapter_chars
        self.chunk_overlap_chars = chunk_overlap_chars

    def filter_safety_and_noise(self, text: str) -> str:
        """Strips dose tables, titration protocols, and boilerplate sections."""
        cleaned = text

        # Strip dose tables
        for pat in DOSE_TABLE_PATTERNS:
            cleaned = pat.sub("<!-- [CLINICAL SAFETY: Dose/titration table stripped] -->", cleaned)

        # Strip boilerplate sections
        for pat in BOILERPLATE_SECTION_PATTERNS:
            cleaned = pat.sub("", cleaned)

        # Normalize multiple blank lines
        cleaned = re.sub(r"\n{3,}", "\n\n", cleaned)
        return cleaned.strip()

    def split_long_chapter(self, title: str, content: str) -> List[Tuple[str, str]]:
        """Splits an overly long chapter into sub-sections using Markdown subheadings or sliding windows."""
        if len(content) <= self.max_chapter_chars:
            return [(title, content)]

        # Try splitting by subheadings: ## or ###
        subheadings = list(re.finditer(r"^(#{1,3}\s+[^\n]+)", content, re.MULTILINE))
        if len(subheadings) >= 1:
            sections = []
            prev_pos = 0
            prev_sub_title = f"{title} (Part 1)"
            for i, match in enumerate(subheadings):
                if match.start() > prev_pos:
                    sub_text = content[prev_pos : match.start()].strip()
                    if len(sub_text) > 50:
                        sections.append((prev_sub_title, sub_text))
                heading_line = match.group(1).lstrip("#").strip()
                prev_sub_title = f"{title} - {heading_line}"
                prev_pos = match.start()

            tail_text = content[prev_pos:].strip()
            if len(tail_text) > 50:
                sections.append((prev_sub_title, tail_text))

            if sections:
                return sections

        # Fallback: sliding window on paragraphs
        paragraphs = content.split("\n\n")
        chunks = []
        current_chunk = []
        current_len = 0
        part_num = 1

        for p in paragraphs:
            p_len = len(p)
            if current_len + p_len > self.max_chapter_chars and current_chunk:
                chunks.append((f"{title} (Part {part_num})", "\n\n".join(current_chunk)))
                part_num += 1
                # retain some overlap if possible
                current_chunk = [current_chunk[-1]] if len(current_chunk) > 1 else []
                current_len = sum(len(x) for x in current_chunk)

            current_chunk.append(p)
            current_len += p_len

        if current_chunk:
            chunks.append((f"{title} (Part {part_num})", "\n\n".join(current_chunk)))

        return chunks

    def process_pdf(
        self,
        pdf_path: Path,
        metadata: Dict[str, Any],
    ) -> List[Document]:
        """Extracts chapters from a PDF file using TOC or heuristic heading segmentation."""
        if metadata.get("permission_status") != PermissionStatus.CLEARED.value:
            raise PermissionError(
                f"Cannot ingest {pdf_path.name}: permission_status is '{metadata.get('permission_status')}', must be 'cleared'"
            )

        try:
            import fitz  # PyMuPDF
        except ImportError:
            raise ImportError("PyMuPDF (fitz) is required to parse PDF books: pip install PyMuPDF")

        doc = fitz.open(pdf_path)
        toc = doc.get_toc()  # [[lvl, title, page], ...]
        chapters = []

        if toc and len(toc) > 1:
            # Segment using Table of Contents
            for i in range(len(toc)):
                lvl, title, start_page = toc[i]
                if lvl > 2:  # only split top-level chapters and major sections
                    continue
                end_page = doc.page_count
                for next_item in toc[i + 1 :]:
                    if next_item[0] <= lvl:
                        end_page = next_item[2] - 1
                        break

                start_idx = max(0, start_page - 1)
                end_idx = min(doc.page_count, max(start_idx + 1, end_page))
                chapter_pages = [doc[p].get_text() for p in range(start_idx, end_idx)]
                raw_text = "\n\n".join(chapter_pages)
                clean_text = self.filter_safety_and_noise(raw_text)

                if len(clean_text) > 300:
                    split_parts = self.split_long_chapter(title, clean_text)
                    for sub_title, sub_content in split_parts:
                        chapters.append((sub_title, sub_content))
        else:
            # Fallback: full document or page-based heuristic
            full_text = "\n\n".join(doc[p].get_text() for p in range(doc.page_count))
            clean_text = self.filter_safety_and_noise(full_text)
            book_title = metadata.get("title", pdf_path.stem)
            split_parts = self.split_long_chapter(book_title, clean_text)
            for sub_title, sub_content in split_parts:
                chapters.append((sub_title, sub_content))

        book_id = metadata.get("id", re.sub(r"[^a-zA-Z0-9_-]", "_", pdf_path.stem.lower()))
        documents = []
        for idx, (ch_title, ch_text) in enumerate(chapters, 1):
            doc_id = f"{book_id}_ch{idx:02d}"
            documents.append(
                Document(
                    id=doc_id,
                    title=f"{metadata.get('title', pdf_path.stem)} - {ch_title}",
                    source=metadata.get("source", pdf_path.name),
                    doc_type=DocType.BOOK,
                    license=metadata.get("license", "Cleared Fair Use / Non-commercial Medical Education"),
                    permission_status=PermissionStatus.CLEARED,
                    language=metadata.get("language", "vi"),
                    content=ch_text,
                    raw_path=str(pdf_path),
                    metadata={
                        **metadata,
                        "chapter_index": idx,
                        "chapter_title": ch_title,
                    },
                )
            )

        return documents
