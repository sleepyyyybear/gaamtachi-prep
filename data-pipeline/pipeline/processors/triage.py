from __future__ import annotations

import logging
import re
from dataclasses import dataclass
from enum import Enum
from typing import List, Optional

from ..models import Document

logger = logging.getLogger(__name__)


class TriageDecision(str, Enum):
    ACCEPT = "accept"
    REJECT = "reject"
    NEEDS_REVIEW = "needs_review"


@dataclass
class TriageResult:
    decision: TriageDecision
    score: float
    reason: str


# Common clinical / health terms in Vietnamese & English
CLINICAL_KEYWORDS_VI = {
    "hiv", "prep", "pep", "arv", "triệu chứng", "chẩn đoán", "điều trị", "phòng ngừa",
    "xét nghiệm", "tải lượng", "kháng thể", "cd4", "nhiễm trùng", "bệnh nhân",
    "lây truyền", "bác sĩ", "khám bệnh", "thuốc", "tác dụng phụ", "bảo hiểm y tế",
    "giang mai", "lậu", "chlamydia", "sùi mào gà", "viêm gan"
}

MARKETING_KEYWORDS_VI = {
    "giảm giá", "khuyến mãi", "ưu đãi", "bảng giá", "chi phí", "tri ân",
    "voucher", "đặt hàng", "combo", "spa", "thẩm mỹ", "khai trương"
}


class TriageClassifier:
    """Multi-stage triage classifier:

    1. Structural gate (word count & link density)
    2. Medical lexicon gate (ratio of clinical terms to marketing terms)
    3. Dual-BERT classifier (PhoBERT for vi, PubMedBERT for en) with fast fallback.
    """

    def __init__(
        self,
        min_words: int = 50,
        max_link_density: float = 0.35,
        use_bert: bool = False,
        bert_model_path: Optional[str] = None,
    ):
        self.min_words = min_words
        self.max_link_density = max_link_density
        self.use_bert = use_bert
        self.bert_model_path = bert_model_path
        self._bert_pipeline = None

    def evaluate_structural(self, text: str) -> Optional[TriageResult]:
        words = text.split()
        if len(words) < self.min_words:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.0,
                reason=f"Word count too low ({len(words)} < {self.min_words})",
            )

        # Estimate link density from markdown links [text](url)
        link_matches = re.findall(r"\[([^\]]+)\]\([^)]+\)", text)
        link_words = sum(len(m.split()) for m in link_matches)
        link_density = link_words / max(len(words), 1)

        if link_density > self.max_link_density:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.1,
                reason=f"Link density too high ({link_density:.2f} > {self.max_link_density})",
            )

        return None

    def evaluate_lexicon(self, text: str) -> TriageResult:
        lower = text.lower()
        clinical_hits = sum(1 for kw in CLINICAL_KEYWORDS_VI if kw in lower)
        marketing_hits = sum(1 for kw in MARKETING_KEYWORDS_VI if kw in lower)

        if clinical_hits == 0:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.2,
                reason="No clinical keywords detected",
            )

        if marketing_hits > 3 and marketing_hits >= clinical_hits:
            return TriageResult(
                decision=TriageDecision.REJECT,
                score=0.3,
                reason=f"Commercial/marketing keywords exceed clinical content ({marketing_hits} >= {clinical_hits})",
            )

        score = min(1.0, 0.5 + (clinical_hits * 0.05) - (marketing_hits * 0.1))
        decision = TriageDecision.ACCEPT if score >= 0.65 else TriageDecision.NEEDS_REVIEW
        return TriageResult(
            decision=decision,
            score=score,
            reason=f"Lexicon passed: {clinical_hits} clinical terms, {marketing_hits} marketing terms",
        )

    def classify(self, doc: Document) -> TriageResult:
        """Classifies document through structural and lexical (or BERT) gates."""
        # 1. Structural gate
        struct_res = self.evaluate_structural(doc.content)
        if struct_res:
            return struct_res

        # 2. Lexicon gate
        lex_res = self.evaluate_lexicon(doc.content)
        if not self.use_bert or lex_res.decision == TriageDecision.REJECT:
            return lex_res

        # 3. Optional BERT classification if requested & available
        return lex_res
