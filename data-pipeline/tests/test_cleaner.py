import unittest
from pipeline.processors.cleaner import ContentCleaner


class TestContentCleaner(unittest.TestCase):
    def test_cleaner_removes_ctas(self):
        cleaner = ContentCleaner()
        raw = (
            "# Hướng dẫn điều trị HIV\n\n"
            "Điều trị ARV cần tuân thủ nghiêm ngặt.\n\n"
            "Đặt lịch khám ngay hotline: 0901234567 để nhận ưu đãi.\n"
            "Bác sĩ chuyên khoa: TS. Nguyễn Văn A\n\n"
            "Cần xét nghiệm tải lượng virus sau 6 tháng."
        )
        cleaned = cleaner.clean(raw)
        self.assertNotIn("0901234567", cleaned)
        self.assertNotIn("Đặt lịch khám", cleaned)
        self.assertNotIn("TS. Nguyễn Văn A", cleaned)
        self.assertIn("Điều trị ARV cần tuân thủ nghiêm ngặt.", cleaned)
        self.assertIn("Cần xét nghiệm tải lượng virus sau 6 tháng.", cleaned)

    def test_cleaner_flattens_markdown_links(self):
        cleaner = ContentCleaner()
        raw = "Xem thêm tại [Thông tin PrEP](https://example.com/prep) và [BYT](https://moh.gov.vn)."
        cleaned = cleaner.clean(raw)
        self.assertEqual(cleaned, "Xem thêm tại Thông tin PrEP và BYT.")


if __name__ == "__main__":
    unittest.main()
