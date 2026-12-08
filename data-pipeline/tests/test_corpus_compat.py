import hashlib
import tempfile
import unittest
from pathlib import Path

from pipeline.corpus_compat import (
    CorpusFileError,
    chunk_document,
    load_corpus_directory,
    parse_document,
    stable_uuid,
)


SAMPLE = (
    "---\n"
    "title: Hướng dẫn PrEP\n"
    "version: 2024\n"
    "language: vi\n"
    "source: Bộ Y tế\n"
    "---\n"
    "Đoạn một nói về cách uống thuốc mỗi ngày.\n\n"
    "Đoạn hai nói về tác dụng phụ thường gặp.\n"
)


class TestCorpusCompatibility(unittest.TestCase):
    def test_parse_matches_go_identity_and_raw_checksum(self):
        document = parse_document(SAMPLE)
        self.assertEqual(document.id, "0a79841d-833e-56b5-a799-fbbd8e8a3bff")
        self.assertEqual(document.id, stable_uuid("Hướng dẫn PrEP|2024|vi"))
        self.assertEqual(document.checksum, hashlib.sha256(SAMPLE.encode("utf-8")).hexdigest())
        self.assertEqual(document.body, "Đoạn một nói về cách uống thuốc mỗi ngày.\n\nĐoạn hai nói về tác dụng phụ thường gặp.")
        self.assertEqual(document.doc_type, "guideline")

    def test_parser_accepts_crlf_but_checksums_original_bytes(self):
        raw = SAMPLE.replace("\n", "\r\n")
        document = parse_document(raw)
        self.assertEqual(document.checksum, hashlib.sha256(raw.encode("utf-8")).hexdigest())
        self.assertNotIn("\r", document.body)

    def test_parser_enforces_review_and_metadata_gates(self):
        for license_name, permission_status, doc_type in (
            ("REVIEW REQUIRED", "cleared", "education"),
            ("MIT", "pending", "education"),
            ("MIT", "cleared", "blog"),
        ):
            content = (
                f"---\ntitle: Draft\nlanguage: en\ndoc_type: {doc_type}\n"
                f"license: {license_name}\npermission_status: {permission_status}\n---\nBody."
            )
            with self.subTest(license=license_name, permission=permission_status, doc_type=doc_type):
                with self.assertRaises(CorpusFileError):
                    parse_document(content, "draft.md")

    def test_chunks_use_go_stable_ids_and_rune_limits(self):
        document = parse_document(
            "---\ntitle: Tiếng Việt\nlanguage: vi\n---\n" + ("Câu dài có dấu chấm. " * 100)
        )
        pieces = chunk_document(document)
        self.assertGreater(len(pieces), 1)
        for index, piece in enumerate(pieces):
            self.assertEqual(piece.index, index)
            self.assertEqual(piece.id, stable_uuid(f"{document.id}#{index}"))
            self.assertLessEqual(len(piece.text), 900)

    def test_loader_reads_only_direct_md_and_txt_files(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            directory = Path(temporary_directory)
            (directory / "a.md").write_text(SAMPLE, encoding="utf-8")
            (directory / "b.TXT").write_text(SAMPLE, encoding="utf-8")
            (directory / "ignore.pdf").write_text("no", encoding="utf-8")
            (directory / "nested").mkdir()
            (directory / "nested" / "nested.md").write_text("bad", encoding="utf-8")

            documents = load_corpus_directory(directory)

        self.assertEqual([document.name for document in documents], ["a.md", "b.TXT"])


if __name__ == "__main__":
    unittest.main()