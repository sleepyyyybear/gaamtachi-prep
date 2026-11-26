from __future__ import annotations

import re


class ContentCleaner:
    """Cleans scraped markdown/text by removing marketing CTAs, boilerplate,

    appointment prompts, and markdown artifacts.
    """

    CTA_PATTERNS = [
        re.compile(r"(?:đặt lịch|đăng ký|hẹn khám|gọi ngay|hotline|liên hệ tư vấn)[^\n.!?]{0,50}(?:\d{3,}[-.\s]?\d{3,}[-.\s]?\d{3,}|\.vn|\.com)", re.IGNORECASE),
        re.compile(r"^\s*(?:đặt lịch khám|tư vấn ngay|liên hệ với chúng tôi|xem thêm bài viết|bài viết liên quan)\s*$", re.IGNORECASE | re.MULTILINE),
        re.compile(r"^\s*hotline:\s*[\d\s.-]+$", re.IGNORECASE | re.MULTILINE),
        re.compile(r"^\s*bác sĩ chuyên khoa\s*:\s*[^\n]+$", re.IGNORECASE | re.MULTILINE),
        re.compile(r"^\s*chuyên khoa\s*:\s*[^\n]+$", re.IGNORECASE | re.MULTILINE),
    ]
    CLINICAL_SAFETY_PATTERNS = [
        re.compile(r"\b\d+(?:[.,]\d+)?\s*(?:mg|mcg|μg|µg|g|ml|l|units?|iu|%)\b", re.IGNORECASE),
        re.compile(
            r"(?:liều|dose|cảnh báo|warning|không tự ý|không ngừng|chống chỉ định|contraindication|"
            r"tác dụng phụ|adverse effect|phản ứng dị ứng|allergic reaction)",
            re.IGNORECASE,
        ),
    ]

    @classmethod
    def _preserve_clinical_match(cls, match: re.Match) -> str:
        matched_text = match.group(0)
        if any(pattern.search(matched_text) for pattern in cls.CLINICAL_SAFETY_PATTERNS):
            return matched_text
        return ""

    def clean(self, text: str) -> str:
        """Applies comprehensive cleaning pipeline to document body."""
        cleaned = text

        # 1. Convert markdown links [text](url) to just text
        cleaned = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", cleaned)

        # 2. Remove markdown images ![alt](url)
        cleaned = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", cleaned)
        cleaned = re.sub(r"!\[[^\]]*\]", "", cleaned)

        # 3. Remove HTML tags and comments
        cleaned = re.sub(r"<!--.*?-->", "", cleaned, flags=re.DOTALL)
        cleaned = re.sub(r"<[^>]+>", "", cleaned)

        # 4. Remove booking CTAs and marketing lines
        for pat in self.CTA_PATTERNS:
            cleaned = pat.sub(self._preserve_clinical_match, cleaned)

        # 5. Remove common crawler artifacts
        cleaned = re.sub(r"Skip to [^\n]+", "", cleaned, flags=re.IGNORECASE)
        cleaned = re.sub(r"^\s*[-*]\s*\[?[A-Z]\]?(\(/health-topics/[^)]*\))?\s*$", "", cleaned, flags=re.MULTILINE)

        # 6. Collapse excessive blank lines
        lines = [line.strip() for line in cleaned.splitlines()]
        filtered_lines = []
        for line in lines:
            if line and line != "!":
                filtered_lines.append(line)
            elif filtered_lines and filtered_lines[-1] != "":
                filtered_lines.append("")

        return "\n\n".join(filtered_lines).strip()
