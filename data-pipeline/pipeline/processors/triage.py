from __future__ import annotations

import json
import logging
import math
import os
import re
from dataclasses import dataclass
from datetime import date, datetime, timezone
from enum import Enum
from pathlib import Path
from typing import Callable, Dict, Optional, Protocol, Tuple, Union

from ..models import DocType, Document, PermissionStatus
from .semantic_triage import DualBertSemanticTriage

logger = logging.getLogger(__name__)
DEFAULT_BERT_THRESHOLD = 0.48


class TriageDecision(str, Enum):
    ACCEPT = "accept"
    REJECT = "reject"
    NEEDS_REVIEW = "needs_review"


@dataclass
class TriageResult:
    decision: TriageDecision
    score: float
    reason: str


CLINICAL_KEYWORDS_VI = (
    "chẩn đoán", "triệu chứng", "nguyên nhân", "phác đồ", "biến chứng", "xét nghiệm", "lâm sàng",
    "điều trị", "bệnh nhân", "bệnh lý", "dược lý", "kháng thể", "kháng nguyên", "nhiễm trùng",
    "viêm nhiễm", "vắc xin", "tiêm chủng", "chỉ số", "huyết áp", "đường huyết", "ung thư", "khối u",
    "hóa trị", "xạ trị", "phẫu thuật", "sinh thiết", "nội soi", "siêu âm", "chụp x-quang",
    "chụp mri", "chụp ct", "cấp cứu", "hồi sức", "truyền dịch", "kháng sinh", "tiểu đường",
    "đái tháo đường", "sốt xuất huyết", "tim mạch", "đột quỵ", "suy thận", "suy gan", "xơ gan",
    "viêm phổi", "viêm gan", "rối loạn", "hội chứng", "tác dụng phụ", "liều dùng", "chống chỉ định",
)
ADMIN_KEYWORDS_VI = (
    "công đoàn", "đoàn thanh niên", "chứng chỉ hành nghề", "giấy phép hành nghề", "người thực hành",
    "đánh giá chất lượng", "báo cáo tài chính", "khen thưởng", "thi đua", "nhiệm kỳ", "đại hội",
    "tuyển dụng", "đấu thầu", "chào thầu", "tết trung thu", "ngày hội", "văn nghệ", "thể thao",
    "hội thi", "từ thiện", "trao quà", "sinh hoạt chuyên đề", "chi bộ", "đảng bộ", "chúc mừng năm mới",
    "quốc tế phụ nữ", "ngày thầy thuốc", "bảng giá viện phí", "đặt lịch khám", "tải ứng dụng",
    "hồ sơ sức khỏe điện tử", "hotline tư vấn",
)
CLINICAL_KEYWORDS_EN = (
    "symptom", "diagnosis", "etiology", "pathology", "treatment", "prognosis", "clinical trial",
    "pharmacotherapy", "complication", "biomarker", "therapy", "syndrome", "disorder", "infection",
    "vaccine", "antibody", "antigen", "adverse effect", "dosage", "contraindication", "pathogen",
    "hypertension", "diabetes", "cardiovascular", "oncology", "carcinoma", "biopsy", "endoscopy",
    "radiology", "magnetic resonance", "computed tomography", "laboratory test", "blood count",
    "pathophysiology",
)
ADMIN_KEYWORDS_EN = (
    "terms of use", "privacy policy", "copyright notice", "disclaimer", "annual report",
    "financial statement", "board of directors", "governance", "career opportunity", "job opening",
    "recruitment", "procurement", "tender", "press release", "newsletter subscription", "donation",
    "fundraising", "cookie policy", "site directory", "all rights reserved",
)
MARKETING_KEYWORDS_VI = ADMIN_KEYWORDS_VI


class SemanticScorer(Protocol):
    def score(self, text: str, language: str) -> Optional[float]:
        ...


SemanticScorerLike = Union[Callable[[str, str], Optional[float]], SemanticScorer]


def _front_matter(content: str) -> Tuple[Dict[str, str], str]:
    lines = content.splitlines()
    if not lines or lines[0].strip() != "---":
        return {}, content
    closing = next((index for index, line in enumerate(lines[1:], 1) if line.strip() == "---"), None)
    if closing is None:
        raise ValueError("raw Markdown header is not closed with ---")
    metadata = {}
    for line in lines[1:closing]:
        key, separator, value = line.partition(":")
        if not separator:
            continue
        value = value.strip()
        if value.startswith('"'):
            try:
                value = json.loads(value)
            except json.JSONDecodeError:
                value = value.strip('"')
        elif value.startswith("'") and value.endswith("'"):
            value = value[1:-1].replace("''", "'")
        metadata[key.strip().lower()] = value
    return metadata, "\n".join(lines[closing + 1:]).lstrip()


def load_raw_document(raw_file: Path) -> Document:
    """Read canonical Markdown .raw or the legacy JSON .raw representation."""
    contents = raw_file.read_text(encoding="utf-8")
    if contents.lstrip().startswith("{"):
        data = json.loads(contents)
        if not isinstance(data, dict):
            raise ValueError("legacy raw JSON must be an object")
        metadata = data.get("metadata") if isinstance(data.get("metadata"), dict) else {}
        source = data.get("source") or metadata.get("url") or raw_file.name
        retrieved = data.get("retrieved") or metadata.get("retrieved_at") or metadata.get("retrieved")
        try:
            doc_type = DocType(data.get("doc_type", DocType.EDUCATION.value))
        except ValueError:
            doc_type = DocType.EDUCATION
        document_metadata = dict(metadata)
        if retrieved:
            document_metadata["retrieved_at"] = retrieved
        return Document(
            id=str(data.get("id") or raw_file.stem),
            title=str(data.get("title") or raw_file.stem),
            source=str(source),
            doc_type=doc_type,
            license="REVIEW REQUIRED",
            permission_status=PermissionStatus.PENDING,
            language=str(data.get("language") or "vi"),
            content=str(data.get("content") or ""),
            metadata=document_metadata,
        )

    metadata, body = _front_matter(contents)
    retrieved = metadata.get("retrieved") or metadata.get("retrieved_at")
    document_metadata = {
        key: value for key, value in metadata.items()
        if key not in {"source", "title", "language", "notice"}
    }
    if retrieved:
        document_metadata["retrieved_at"] = retrieved
    return Document(
        id=raw_file.stem,
        title=metadata.get("title") or raw_file.stem,
        source=metadata.get("source") or raw_file.name,
        doc_type=DocType.EDUCATION,
        license="REVIEW REQUIRED",
        permission_status=PermissionStatus.PENDING,
        language=metadata.get("language") or "vi",
        content=body,
        metadata=document_metadata,
    )


def write_review_draft(raw_file: Path, doc: Document, content: str, out_dir: Path) -> Optional[Path]:
    """Write a non-ingestable draft and preserve reviewer edits on subsequent runs."""
    out_dir.mkdir(parents=True, exist_ok=True)
    draft_file = out_dir / f"{raw_file.stem}.md"
    if draft_file.exists():
        logger.info("review draft already exists, leaving it untouched: %s", draft_file.name)
        return None

    retrieved_at = doc.metadata.get("retrieved_at", "")
    if isinstance(retrieved_at, datetime):
        retrieved = retrieved_at.astimezone(timezone.utc).date().isoformat()
    elif isinstance(retrieved_at, date):
        retrieved = retrieved_at.isoformat()
    else:
        match = re.match(r"\d{4}-\d{2}-\d{2}", str(retrieved_at))
        retrieved = match.group(0) if match else datetime.now(timezone.utc).date().isoformat()

    def safe_scalar(value: str) -> str:
        return re.sub(r"\s+", " ", str(value)).strip()

    translation_metadata = "".join(
        f"{key}: {safe_scalar(doc.metadata[key])}\n"
        for key in (
            "translation_of",
            "translation_provider",
            "translation_model",
            "translation_source_checksum",
        )
        if doc.metadata.get(key)
    )
    front_matter = (
        "---\n"
        f"title: {safe_scalar(doc.title)}\n"
        f"version: crawl-{retrieved}\n"
        f"language: {safe_scalar(doc.language)}\n"
        f"{translation_metadata}"
        f"source: {safe_scalar(doc.source)}\n"
        "doc_type: education\n"
        "license: REVIEW REQUIRED\n"
        "permission_status: pending\n"
        "---\n\n"
    )
    with draft_file.open("x", encoding="utf-8", newline="\n") as draft:
        draft.write(front_matter)
        draft.write(content.strip() + "\n")
    os.chmod(draft_file, 0o644)
    return draft_file


class TriageClassifier:
    """Structural, classical lexicon, then fail-closed Dual-BERT triage cascade."""

    def __init__(
        self,
        min_words: Optional[int] = None,
        max_link_density: float = 0.35,
        use_bert: bool = True,
        bert_model_path: Optional[str] = None,
        bert_threshold: Optional[float] = None,
        semantic_scorer: Optional[SemanticScorerLike] = None,
    ):
        self.min_words = min_words
        self.max_link_density = max_link_density
        self.use_bert = use_bert
        self.bert_model_path = bert_model_path
        threshold = bert_threshold
        if threshold is None:
            threshold = float(os.environ.get("TRIAGE_BERT_THRESHOLD", str(DEFAULT_BERT_THRESHOLD)))
        if not 0.0 <= threshold <= 1.0:
            raise ValueError("BERT threshold must be between 0 and 1")
        self.bert_threshold = float(threshold)
        self.semantic_scorer = semantic_scorer
        if self.semantic_scorer is None and self.use_bert:
            self.semantic_scorer = DualBertSemanticTriage()

    @staticmethod
    def _lead_text(text: str, title: str = "") -> str:
        lead_parts = [title.strip()] if title.strip() else []
        for paragraph in text.split("\n\n"):
            paragraph = paragraph.strip()
            if len(paragraph) > 30:
                lead_parts.append(paragraph)
                if len(lead_parts) >= 4:
                    break
        return ". ".join(lead_parts)[:400]

    def evaluate_structural(self, text: str, title: str = "") -> Optional[TriageResult]:
        words = text.split()
        if self.min_words is not None and len(words) < self.min_words:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.0,
                reason=f"Word count too low ({len(words)} < {self.min_words})",
            )

        total_length = len(text)
        link_texts = re.findall(r"\[([^\]]+)\]\([^)]+\)", text)
        link_density = sum(len(link) for link in link_texts) / (total_length + 1)
        if total_length > 800 and link_density > self.max_link_density:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.1,
                reason=f"Link density too high ({link_density:.2f} > {self.max_link_density})",
            )

        lead = self._lead_text(text, title)
        if len(lead.strip()) < 50:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.0,
                reason=f"Readable lead too short ({len(lead.strip())} < 50)",
            )
        return None

    @staticmethod
    def _lexicon_counts(text: str, language: str) -> Tuple[int, int]:
        lower = text.lower()
        clinical_terms, admin_terms = (
            (CLINICAL_KEYWORDS_EN, ADMIN_KEYWORDS_EN)
            if language.lower() == "en"
            else (CLINICAL_KEYWORDS_VI, ADMIN_KEYWORDS_VI)
        )
        clinical = sum(1 for term in clinical_terms if term in lower)
        administrative = sum(1 for term in admin_terms if term in lower)
        return clinical, administrative

    def evaluate_lexicon(self, text: str, language: str = "vi") -> TriageResult:
        clinical, administrative = self._lexicon_counts(text, language)
        total = clinical + administrative
        score = clinical / (clinical + administrative * 2) if total else 0.50

        if (clinical >= 2 and administrative == 0) or (score >= 0.70 and clinical >= 3):
            return TriageResult(
                decision=TriageDecision.ACCEPT,
                score=score,
                reason=f"Classical clinical fast pass ({clinical} clinical, {administrative} administrative terms)",
            )
        if (
            (administrative >= 1 and clinical == 0)
            or (score <= 0.20 and administrative >= 2)
            or (score <= 0.35 and administrative >= 3 and clinical <= 1)
        ):
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=score,
                reason=f"Classical administrative reject ({clinical} clinical, {administrative} administrative terms)",
            )
        return TriageResult(
            decision=TriageDecision.NEEDS_REVIEW,
            score=score,
            reason=f"Lexicon gray zone ({clinical} clinical, {administrative} administrative terms)",
        )

    def classify(self, doc: Document) -> TriageResult:
        structural = self.evaluate_structural(doc.content, doc.title)
        if structural:
            return structural

        lead = self._lead_text(doc.content, doc.title)
        lexical = self.evaluate_lexicon(lead, doc.language)
        if lexical.decision != TriageDecision.NEEDS_REVIEW:
            return lexical
        if not self.use_bert or self.semantic_scorer is None:
            return TriageResult(
                decision=TriageDecision.NEEDS_REVIEW,
                score=lexical.score,
                reason=f"{lexical.reason}; semantic model unavailable, left unapproved",
            )

        try:
            scorer = self.semantic_scorer
            semantic_score = scorer(lead, doc.language) if callable(scorer) else scorer.score(lead, doc.language)
            if semantic_score is None:
                raise RuntimeError("semantic model unavailable")
            semantic_score = float(semantic_score)
            if not math.isfinite(semantic_score) or not 0.0 <= semantic_score <= 1.0:
                raise ValueError("semantic score must be between 0 and 1")
        except Exception as exc:
            logger.warning("Semantic triage unavailable for %s: %s", doc.id, exc)
            return TriageResult(
                decision=TriageDecision.NEEDS_REVIEW,
                score=lexical.score,
                reason=f"{lexical.reason}; semantic model unavailable, left unapproved",
            )

        decision = TriageDecision.ACCEPT if semantic_score >= self.bert_threshold else TriageDecision.REJECT
        return TriageResult(
            decision=decision,
            score=semantic_score,
            reason=f"Dual-BERT score {semantic_score:.3f} at threshold {self.bert_threshold:.3f}",
        )
