import unittest
from pipeline.collectors.books import BookCollector


class TestBookCollector(unittest.TestCase):
    def test_dose_table_filtering(self):
        collector = BookCollector()
        raw = (
            "# Phác đồ điều trị nhiễm khuẩn\n\n"
            "Nguyên tắc sử dụng kháng sinh cần dựa trên kháng sinh đồ.\n\n"
            "| Thuốc | Liều dùng | Đường dùng |\n"
            "| Amoxicillin | 500mg tid | Uống |\n"
            "| Ceftriaxone | 1g qd | Tiêm IV |\n\n"
            "Theo dõi chức năng gan thận của bệnh nhân."
        )
        cleaned = collector.filter_safety_and_noise(raw)
        self.assertNotIn("Amoxicillin", cleaned)
        self.assertNotIn("500mg tid", cleaned)
        self.assertIn("[CLINICAL SAFETY: Dose/titration table stripped]", cleaned)
        self.assertIn("Nguyên tắc sử dụng kháng sinh cần dựa trên kháng sinh đồ.", cleaned)

    def test_split_long_chapter_by_subheadings(self):
        collector = BookCollector(max_chapter_chars=500)
        section1 = "Nội dung phần 1: " + ("kiến thức cơ bản về HIV. " * 30)
        section2 = "Nội dung phần 2: " + ("chẩn đoán xét nghiệm miễn dịch. " * 30)
        chapter_content = f"# Giới thiệu\n\n{section1}\n\n## Chẩn đoán xét nghiệm\n\n{section2}"

        parts = collector.split_long_chapter("Chương 1", chapter_content)
        self.assertGreaterEqual(len(parts), 2)
        self.assertIn("Chương 1", parts[0][0])
        self.assertIn("Chẩn đoán xét nghiệm", parts[1][0])


if __name__ == "__main__":
    unittest.main()
