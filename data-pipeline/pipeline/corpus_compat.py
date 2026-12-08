"""Parser and chunker compatible with the Go advisor corpus format."""

from dataclasses import dataclass
import hashlib
from pathlib import Path
import uuid

MAX_CHUNK_RUNES = 900


class CorpusFileError(ValueError):
    """A curated corpus file is invalid or not safe to ingest."""


@dataclass(frozen=True)
class CorpusDocument:
    id: str
    title: str
    version: str
    language: str
    source: str
    checksum: str
    doc_type: str
    license: str
    permission_status: str
    body: str
    name: str = "<content>"


@dataclass(frozen=True)
class CorpusPiece:
    id: str
    index: int
    text: str


@dataclass(frozen=True)
class IndexedChunk:
    id: str
    document_id: str
    title: str
    version: str
    language: str
    doc_type: str
    text: str
    dense: list[float]


def stable_uuid(value: str) -> str:
    raw = bytearray(hashlib.sha256(value.encode("utf-8")).digest()[:16])
    raw[6] = (raw[6] & 0x0F) | 0x50
    raw[8] = (raw[8] & 0x3F) | 0x80
    return str(uuid.UUID(bytes=bytes(raw)))


def parse_document(content: str, name: str = "<content>") -> CorpusDocument:
    lines = content.split("\n")
    lines = [line[:-1] if line.endswith("\r") else line for line in lines]
    if not lines or lines[0].strip() != "---":
        raise CorpusFileError(f"{name}: file must start with a --- header")

    fields = {}
    closing_line = None
    for index, raw_line in enumerate(lines[1:], start=1):
        line = raw_line.strip()
        if line == "---":
            closing_line = index
            break
        key, separator, value = line.partition(":")
        if separator:
            fields[key.strip().lower()] = value.strip()
    if closing_line is None:
        raise CorpusFileError(f"{name}: header is not closed with ---")

    title = fields.get("title", "")
    version = fields.get("version", "")
    language = fields.get("language", "")
    source = fields.get("source", "")
    doc_type = fields.get("doc_type", "") or "guideline"
    license_name = fields.get("license", "")
    permission_status = fields.get("permission_status", "")

    if license_name.strip("\"'").lower() == "review required":
        raise CorpusFileError(
            f"{name}: review-required draft cannot be loaded before license and permission approval"
        )
    if permission_status and permission_status.strip("\"'").lower() != "cleared":
        raise CorpusFileError(f"{name}: permission_status {permission_status!r} is not cleared")
    if doc_type not in {"guideline", "book", "education", "research"}:
        raise CorpusFileError(
            f"{name}: invalid doc_type {doc_type!r}: must be guideline, book, education, or research"
        )

    body = "\n".join(lines[closing_line + 1 :]).strip()
    if not title or not body or language not in {"en", "vi"}:
        raise CorpusFileError(f"{name}: title, body and language (en or vi) are required")

    checksum = hashlib.sha256(content.encode("utf-8")).hexdigest()
    document_id = stable_uuid(f"{title}|{version}|{language}")
    return CorpusDocument(
        id=document_id,
        title=title,
        version=version,
        language=language,
        source=source,
        checksum=checksum,
        doc_type=doc_type,
        license=license_name,
        permission_status=permission_status,
        body=body,
        name=name,
    )


def load_corpus_directory(directory: Path) -> list[CorpusDocument]:
    if not directory.is_dir():
        raise ValueError(f"corpus input directory does not exist: {directory}")
    documents = []
    for path in sorted(directory.iterdir(), key=lambda item: item.name):
        if not path.is_file() or path.suffix.lower() not in {".md", ".txt"}:
            continue
        try:
            raw_content = path.read_bytes()
            content = raw_content.decode("utf-8")
        except UnicodeDecodeError as error:
            raise CorpusFileError(f"{path.name}: corpus file must be UTF-8") from error
        documents.append(parse_document(content, path.name))
    return documents


def _split_long_paragraph(paragraph: str) -> list[str]:
    if len(paragraph) <= MAX_CHUNK_RUNES:
        return [paragraph]

    parts = []
    current = ""
    for word in paragraph.split():
        if len(current) + 1 + len(word) > MAX_CHUNK_RUNES:
            if current:
                parts.append(current.strip())
                current = ""
        if current:
            current += " "
        current += word
        if word.endswith((".", "!", "?")) and len(current) > MAX_CHUNK_RUNES * 2 // 3:
            parts.append(current.strip())
            current = ""
    if current:
        parts.append(current.strip())
    return parts


def chunk_document(document: CorpusDocument) -> list[CorpusPiece]:
    units = []
    for paragraph in document.body.split("\n\n"):
        normalized = " ".join(paragraph.split())
        if normalized:
            units.extend(_split_long_paragraph(normalized))

    pieces = []
    current = ""
    for unit in units:
        if current and len(current) + 1 + len(unit) > MAX_CHUNK_RUNES:
            index = len(pieces)
            pieces.append(
                CorpusPiece(
                    id=stable_uuid(f"{document.id}#{index}"),
                    index=index,
                    text=current.strip(),
                )
            )
            current = ""
        if current:
            current += " "
        current += unit
    if current.strip():
        index = len(pieces)
        pieces.append(
            CorpusPiece(
                id=stable_uuid(f"{document.id}#{index}"),
                index=index,
                text=current.strip(),
            )
        )
    return pieces