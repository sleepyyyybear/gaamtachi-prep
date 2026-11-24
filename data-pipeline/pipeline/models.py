from __future__ import annotations

from dataclasses import asdict, dataclass, field
from enum import Enum
from typing import Any, Dict, List, Optional


class DocType(str, Enum):
    GUIDELINE = "guideline"
    BOOK = "book"
    EDUCATION = "education"
    RESEARCH = "research"


class PermissionStatus(str, Enum):
    CLEARED = "cleared"
    PENDING = "pending"
    RESTRICTED = "restricted"
    REJECTED = "rejected"


@dataclass
class Document:
    id: str
    title: str
    source: str
    doc_type: DocType = DocType.GUIDELINE
    license: str = "Unknown"
    permission_status: PermissionStatus = PermissionStatus.CLEARED
    language: str = "vi"
    content: str = ""
    raw_path: Optional[str] = None
    metadata: Dict[str, Any] = field(default_factory=dict)

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["doc_type"] = self.doc_type.value
        d["permission_status"] = self.permission_status.value
        return d


@dataclass
class Chunk:
    id: str
    doc_id: str
    chunk_index: int
    title: str
    source: str
    heading: str
    content: str
    doc_type: DocType = DocType.GUIDELINE
    category: Optional[str] = None
    embedding: Optional[List[float]] = None

    def to_dict(self) -> Dict[str, Any]:
        d = asdict(self)
        d["doc_type"] = self.doc_type.value
        return d
