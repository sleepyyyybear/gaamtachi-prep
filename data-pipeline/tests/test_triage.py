import unittest
from pipeline.models import DocType, Document, PermissionStatus
from pipeline.processors.triage import TriageClassifier, TriageDecision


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
        content = " ".join([f"[Link {i}](https://example.com/{i})" for i in range(25)])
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


if __name__ == "__main__":
    unittest.main()
