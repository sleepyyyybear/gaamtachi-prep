#!/usr/bin/env python3
"""
book2corpus.py - Convert plain-language medical book sources (PDF/EPUB/HTML)
into flat markdown files for the Gaâmtachi Advisor corpus.

Adheres strictly to docs/SOURCES_AND_CRAWLER_SPEC.md:
- Only converts sources marked permission_status == "cleared".
- Strips TOC, index, frontmatter/backmatter, dose tables, and boilerplate.
- Writes flat markdown files under <out>/<lang>/ with YAML frontmatter:
  title: <title>: <chapter>
  version: <edition>
  language: <language>
  source: <source>
  license: <license>
  doc_type: <doc_type>
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path

def slugify(text: str) -> str:
    text = text.lower().strip()
    text = re.sub(r"[^\w\s-]", "", text)
    return re.sub(r"[-\s]+", "-", text)

def clean_text(text: str, strip_regexes: list, drop_sections: list) -> str:
    # 1. Drop sections matching drop_sections_matching keywords
    lines = text.split("\n")
    cleaned_lines = []
    skipping_section = False
    
    for line in lines:
        stripped = line.strip()
        # Check if line indicates start of a dropped section (e.g. Dose Table, Index)
        should_drop_sec = any(
            re.search(rf"\b{re.escape(drop_pat)}\b", stripped, re.IGNORECASE)
            for drop_pat in drop_sections
        )
        if should_drop_sec and len(stripped) < 80:
            skipping_section = True
            continue
        elif skipping_section:
            # End section drop if we encounter an obvious next heading or empty separation followed by regular prose
            if re.match(r"^#{1,3}\s+", stripped) or (stripped == "" and len(cleaned_lines) > 0 and len(cleaned_lines[-1]) > 100):
                skipping_section = False
            else:
                continue

        cleaned_lines.append(line)
        
    result = "\n".join(cleaned_lines)

    # 2. Strip custom regexes (headers, footers, page numbers)
    for pattern in strip_regexes:
        result = re.sub(pattern, "", result)

    # 3. Strip dose table patterns (e.g. "Dose: ... mg", "Take X tablets daily...")
    dose_table_pattern = r"(?i)(\|?\s*(?:Dosage|Dose|Liều dùng|Cách dùng|Medicine|Thuốc)\s*\|.*?(?:\n\s*\n|\Z))"
    result = re.sub(dose_table_pattern, "\n[Clinical dosage table omitted for patient safety]\n", result, flags=re.DOTALL)

    # 4. Normalize multiple blank lines and whitespace
    result = re.sub(r"\n{3,}", "\n\n", result).strip()
    return result

def extract_pdf_chapters(pdf_path: str, manifest: dict) -> list:
    try:
        import fitz  # PyMuPDF
    except ImportError:
        print(f"Error: pymupdf (fitz) is required to convert PDF files: {pdf_path}", file=sys.stderr)
        print("Please install requirements: pip install -r tool/requirements-book.txt", file=sys.stderr)
        sys.exit(1)

    doc = fitz.open(pdf_path)
    drop_pages = set(manifest.get("drop_pages", []))
    strip_regexes = manifest.get("strip_regex", [])
    drop_sections = manifest.get("drop_sections_matching", [])
    chapters = manifest.get("chapters", [])

    results = []

    if chapters:
        for ch in chapters:
            ch_title = ch.get("title", "Chapter")
            start_p = ch.get("start_page", 1) - 1  # 0-indexed
            end_p = ch.get("end_page", len(doc))   # inclusive
            
            ch_text_parts = []
            for p_num in range(max(0, start_p), min(len(doc), end_p)):
                page_1indexed = p_num + 1
                if page_1indexed in drop_pages:
                    continue
                page = doc.load_page(p_num)
                ch_text_parts.append(page.get_text("text"))

            raw_ch_text = "\n\n".join(ch_text_parts)
            cleaned = clean_text(raw_ch_text, strip_regexes, drop_sections)
            if cleaned:
                results.append((ch_title, cleaned))
    else:
        # No explicit chapters: extract full document (excluding drop_pages)
        full_parts = []
        for p_num in range(len(doc)):
            page_1indexed = p_num + 1
            if page_1indexed in drop_pages:
                continue
            page = doc.load_page(p_num)
            full_parts.append(page.get_text("text"))
        cleaned = clean_text("\n\n".join(full_parts), strip_regexes, drop_sections)
        if cleaned:
            results.append(("Full Document", cleaned))

    doc.close()
    return results

def extract_epub_chapters(epub_path: str, manifest: dict) -> list:
    try:
        import ebooklib
        from ebooklib import epub
        from bs4 import BeautifulSoup
    except ImportError:
        print(f"Error: ebooklib and beautifulsoup4 are required to convert EPUB files: {epub_path}", file=sys.stderr)
        print("Please install requirements: pip install -r tool/requirements-book.txt", file=sys.stderr)
        sys.exit(1)

    book = epub.read_epub(epub_path)
    strip_regexes = manifest.get("strip_regex", [])
    drop_sections = manifest.get("drop_sections_matching", [])

    results = []
    idx = 1
    for item in book.get_items():
        if item.get_type() == ebooklib.ITEM_DOCUMENT:
            soup = BeautifulSoup(item.get_content(), "html.parser")
            # Strip script, style, image tags
            for s in soup(["script", "style", "img", "svg"]):
                s.decompose()
            
            title_tag = soup.find(["h1", "h2", "title"])
            ch_title = title_tag.get_text().strip() if title_tag else f"Chapter {idx}"
            text = soup.get_text(separator="\n\n")
            cleaned = clean_text(text, strip_regexes, drop_sections)
            if len(cleaned) > 200:
                results.append((ch_title, cleaned))
                idx += 1
    return results

def process_manifest(manifest_path: str, out_root: str):
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    slug = manifest.get("slug")
    title = manifest.get("title")
    edition = manifest.get("edition", "")
    language = manifest.get("language", "en")
    source = manifest.get("source", "")
    license_text = manifest.get("license", "")
    doc_type = manifest.get("doc_type", "book")
    perm_status = manifest.get("permission_status", "pending").lower().strip()
    input_file = manifest.get("input")
    input_type = manifest.get("input_type", "").lower()

    if not slug or not title or not input_file:
        print(f"Skipping {manifest_path}: missing required fields (slug, title, input)", file=sys.stderr)
        return

    # Critical compliance gate: Tier A/B permission check
    if perm_status != "cleared":
        print(f"[PERMISSION GATE] Skipping '{title}' ({slug}): permission_status is '{perm_status}'.")
        print(f"  Only 'cleared' manifests can be converted into corpus text.")
        print(f"  Evidence path required: {manifest.get('permission_evidence', 'none')}")
        return

    # Resolve input path relative to manifest directory or manifest_path
    manifest_dir = Path(manifest_path).parent
    full_input = Path(input_file)
    if not full_input.is_absolute():
        full_input = (manifest_dir.parent / input_file).resolve()
        if not full_input.exists():
            full_input = (Path.cwd() / input_file).resolve()

    if not full_input.exists():
        print(f"[MISSING INPUT] Cannot find input file for {slug}: {full_input}", file=sys.stderr)
        return

    print(f"Converting '{title}' ({slug}) from {full_input}...")
    
    if input_type == "pdf" or str(full_input).endswith(".pdf"):
        chapters = extract_pdf_chapters(str(full_input), manifest)
    elif input_type == "epub" or str(full_input).endswith(".epub"):
        chapters = extract_epub_chapters(str(full_input), manifest)
    else:
        print(f"Unsupported input type for {slug}: {input_type}", file=sys.stderr)
        return

    dest_dir = Path(out_root) / language
    dest_dir.mkdir(parents=True, exist_ok=True)

    written = 0
    for ch_title, body_text in chapters:
        ch_slug = slugify(ch_title)[:50]
        out_filename = f"{slug}-{ch_slug}.md" if ch_slug else f"{slug}.md"
        out_path = dest_dir / out_filename

        content_parts = [
            "---",
            f"title: {title}: {ch_title}",
            f"version: {edition}",
            f"language: {language}",
            f"source: {source}",
            f"license: {license_text}",
            f"doc_type: {doc_type}",
            "---",
            "",
            body_text,
            ""
        ]

        with open(out_path, "w", encoding="utf-8") as out_f:
            out_f.write("\n".join(content_parts))
        written += 1

    print(f"  Successfully wrote {written} corpus files to {dest_dir}/")

def main():
    parser = argparse.ArgumentParser(description="Convert approved plain-language books to Advisor corpus files")
    parser.add_argument("--manifest-dir", default="corpus-books/manifests", help="Directory containing book manifests")
    parser.add_argument("--manifest", help="Specific manifest file to process")
    parser.add_argument("--out", default="corpus-books", help="Output directory for generated corpus")
    args = parser.parse_args()

    if args.manifest:
        process_manifest(args.manifest, args.out)
    else:
        m_dir = Path(args.manifest_dir)
        if not m_dir.exists():
            print(f"Manifest directory not found: {m_dir}")
            return
        manifest_files = sorted(m_dir.glob("*.json"))
        if not manifest_files:
            print(f"No manifest files (*.json) found in {m_dir}")
            return
        for mf in manifest_files:
            process_manifest(str(mf), args.out)

if __name__ == "__main__":
    main()
