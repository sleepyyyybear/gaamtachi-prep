import json
import tempfile
import unittest
from argparse import Namespace
from pathlib import Path
from unittest.mock import patch

from pipeline.cli import cmd_triage
from pipeline.models import DocType, Document, PermissionStatus
from pipeline.processors.triage import TriageClassifier, TriageDecision
from pipeline.processors.cleaner import ContentCleaner
from pipeline.processors.semantic_triage import DualBertSemanticTriage


class TestTriageClassifier(unittest.TestCase):
    def test_triage_rejects_low_word_count(self):
        classifier = TriageClassifier(min_words=50)
        doc = Document(
            id="short_doc",
            title="Quá ngắn",
            source="test",
            content="Bài viết này chỉ có vài từ.",
        )
        res = classifier.classify(doc)
        self.assertEqual(res.decision, TriageDecision.REJECT)
        self.assertIn("Word count too low", res.reason)

    def test_triage_rejects_high_link_density(self):
        classifier = TriageClassifier(min_words=20, max_link_density=0.3)
        anchor = "directory entry with patient information and clinical resources "
        content = " ".join([f"[{anchor * 2}](https://example.com/{i})" for i in range(25)])
        doc = Document(
            id="link_farm",
            title="Link farm",
            source="test",
            content=content,
        )
        res = classifier.classify(doc)
        self.assertEqual(res.decision, TriageDecision.REJECT)
        self.assertIn("Link density too high", res.reason)

    def test_triage_accepts_clinical_content(self):
        classifier = TriageClassifier(min_words=30)
        clinical_text = (
            "Phác đồ điều trị HIV bằng thuốc ARV yêu cầu xét nghiệm tải lượng virus và đo lường CD4 định kỳ. "
            "Bệnh nhân sử dụng PrEP dự phòng trước phơi nhiễm cần được tư vấn về tác dụng phụ và tuân thủ liều dùng. "
            "Khi xuất hiện triệu chứng nhiễm trùng cơ hội, bác sĩ cần tiến hành chẩn đoán và chỉ định phác đồ phù hợp. "
            "Phòng ngừa lây truyền HIV từ mẹ sang con là một trong những mục tiêu y tế cộng đồng quan trọng nhất."
        )
        doc = Document(
            id="prep_guide",
            title="Hướng dẫn PrEP",
            source="CDC",
            content=clinical_text,
        )
        res = classifier.classify(doc)
        self.assertEqual(res.decision, TriageDecision.ACCEPT)
        self.assertGreaterEqual(res.score, 0.65)

    def test_triage_rejects_administrative_lexicon_fast(self):
        content = (
            "Hoạt động công đoàn và đoàn thanh niên tổ chức thi đua, khen thưởng, hội thi văn nghệ "
            "và các hoạt động từ thiện tại bệnh viện trong năm nay. " * 4
        )
        doc = Document(id="hospital_news", title="Hoạt động bệnh viện", source="test", content=content)

        result = TriageClassifier().classify(doc)

        self.assertEqual(result.decision, TriageDecision.REJECT)
        self.assertIn("administrative", result.reason.lower())

    def test_english_clinical_lexicon_fast_passes_without_semantic_model(self):
        content = (
            "Clinical diagnosis of diabetes requires laboratory tests and careful assessment of symptoms. "
            "Pharmacotherapy and treatment plans should account for complications and contraindications. "
        ) * 4
        doc = Document(id="english-guidance", title="Diabetes care", source="test", language="en", content=content)

        result = TriageClassifier().classify(doc)

        self.assertEqual(result.decision, TriageDecision.ACCEPT)
        self.assertIn("Classical clinical fast pass", result.reason)

    def test_gray_zone_uses_semantic_score_and_configured_threshold(self):
        neutral_content = "This article describes general community services and daily routines. " * 20
        doc = Document(id="gray", title="Community information", source="test", language="en", content=neutral_content)
        classifier = TriageClassifier(semantic_scorer=lambda _text, _language: 0.55, bert_threshold=0.50)

        result = classifier.classify(doc)

        self.assertEqual(result.decision, TriageDecision.ACCEPT)
        self.assertEqual(result.score, 0.55)
        self.assertIn("BERT", result.reason)

    def test_gray_zone_stays_unapproved_when_semantic_model_is_unavailable(self):
        neutral_content = "This article describes general community services and daily routines. " * 20
        doc = Document(id="gray", title="Community information", source="test", language="en", content=neutral_content)
        classifier = TriageClassifier(semantic_scorer=lambda _text, _language: None)

        result = classifier.classify(doc)

        self.assertEqual(result.decision, TriageDecision.NEEDS_REVIEW)
        self.assertIn("unavailable", result.reason.lower())

    def test_gray_zone_below_bert_threshold_is_rejected(self):
        neutral_content = "This article describes general community services and daily routines. " * 20
        doc = Document(id="gray", title="Community information", source="test", language="en", content=neutral_content)
        classifier = TriageClassifier(semantic_scorer=lambda _text, _language: 0.47)

        result = classifier.classify(doc)

        self.assertEqual(result.decision, TriageDecision.REJECT)
        self.assertEqual(result.score, 0.47)

    def test_dual_bert_model_load_failure_is_cached_and_fails_closed(self):
        semantic = DualBertSemanticTriage()
        with patch.object(semantic, "_load_model", side_effect=OSError("model weights missing")) as load_model:
            self.assertIsNone(semantic.score("general text", "en"))
            self.assertIsNone(semantic.score("more general text", "en"))
        load_model.assert_called_once_with("en")

    def test_triage_cli_requires_a_separate_review_directory(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            input_dir = Path(temp_dir) / "raw"
            input_dir.mkdir()
            args = Namespace(input_dir=str(input_dir), out_dir=str(input_dir / "review"), bert_threshold=None)

            with self.assertRaisesRegex(ValueError, "separate from the raw input"):
                cmd_triage(args)

    def test_triage_cli_reads_markdown_and_legacy_json_raw_and_writes_review_drafts_only(self):
        clinical_content = (
            "Phác đồ điều trị HIV bằng thuốc ARV yêu cầu xét nghiệm tải lượng virus và đo lường CD4 định kỳ. "
            "Bệnh nhân sử dụng PrEP dự phòng trước phơi nhiễm cần được tư vấn về tác dụng phụ và tuân thủ liều dùng. "
            "Khi xuất hiện triệu chứng nhiễm trùng cơ hội, bác sĩ cần tiến hành chẩn đoán và chỉ định phác đồ phù hợp. "
            "Phòng ngừa lây truyền HIV từ mẹ sang con là một trong những mục tiêu y tế cộng đồng quan trọng nhất."
        )
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            raw_dir = root / "raw"
            review_dir = root / "review-drafts"
            raw_dir.mkdir()
            (raw_dir / "canonical.raw").write_text(
                "---\n"
                'source: "https://example.org/hiv-guide"\n'
                'title: "Hướng dẫn HIV"\n'
                "retrieved: 2026-11-25\n"
                "language: vi\n"
                "translation_of: source-guide\n"
                "translation_provider: google-ai-studio\n"
                "translation_model: gemini-3.8-flash\n"
                "translation_source_checksum: abc123\n"
                'notice: "Raw crawl material. Do not ingest."\n'
                "---\n\n"
                + clinical_content,
                encoding="utf-8",
            )
            (raw_dir / "legacy.raw").write_text(json.dumps({
                "id": "legacy",
                "title": "Hướng dẫn PrEP",
                "source": "https://example.org/prep-guide",
                "language": "vi",
                "permission_status": "pending",
                "content": clinical_content,
            }), encoding="utf-8")
            args = Namespace(input_dir=str(raw_dir), out_dir=str(review_dir), bert_threshold=None)

            with patch("pipeline.cli.BackendCorpusDistributor") as distributor:
                cmd_triage(args)
                distributor.assert_not_called()

            drafts = sorted(review_dir.glob("*.md"))
            self.assertEqual([path.name for path in drafts], ["canonical.md", "legacy.md"])
            for draft in drafts:
                content = draft.read_text(encoding="utf-8")
                self.assertIn("version: crawl-", content)
                self.assertIn("doc_type: education", content)
                self.assertIn("license: REVIEW REQUIRED", content)
                self.assertIn("permission_status: pending", content)
            self.assertIn("source: https://example.org/hiv-guide", drafts[0].read_text(encoding="utf-8"))
            self.assertIn("translation_of: source-guide", drafts[0].read_text(encoding="utf-8"))
            self.assertIn("translation_provider: google-ai-studio", drafts[0].read_text(encoding="utf-8"))
            self.assertIn("translation_source_checksum: abc123", drafts[0].read_text(encoding="utf-8"))
            self.assertNotIn(".raw", "".join(path.name for path in review_dir.iterdir()))

            drafts[0].write_text("reviewer changes", encoding="utf-8")
            cmd_triage(args)
            self.assertEqual(drafts[0].read_text(encoding="utf-8"), "reviewer changes")

    def test_cleaner_preserves_dose_and_clinical_warning_in_cta_line(self):
        text = "Bác sĩ chuyên khoa: Liều 500 mg, không tự ý ngừng thuốc khi xuất hiện tác dụng phụ."

        cleaned = ContentCleaner().clean(text)

        self.assertIn("500 mg", cleaned)
        self.assertIn("không tự ý ngừng thuốc", cleaned)


if __name__ == "__main__":
    unittest.main()
