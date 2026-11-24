import sqlite3
import tempfile
import unittest
from pathlib import Path

from pipeline.distributors.backend_corpus import BackendCorpusDistributor
from pipeline.distributors.mobile_zvec import MobileZvecDistributor
from pipeline.distributors.sqlite_corpus import (
    SqliteCorpusDistributor,
    compute_sparse_vector,
    fold_vietnamese,
    tokenize_sparse,
)
from pipeline.models import DocType, Document, PermissionStatus


class TestDistributors(unittest.TestCase):
    def test_backend_corpus_distributor(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            dist = BackendCorpusDistributor(Path(tmp_dir))
            doc = Document(
                id="doc_test_01",
                title="Hướng dẫn điều trị",
                source="BYT",
                doc_type=DocType.GUIDELINE,
                license="CC-BY",
                permission_status=PermissionStatus.CLEARED,
                content="Nội dung phác đồ điều trị.",
            )
            out_file = dist.export_document(doc)
            self.assertTrue(out_file.exists())
            text = out_file.read_text(encoding="utf-8")
            self.assertIn("doc_type: guideline", text)
            self.assertIn("permission_status: cleared", text)
            self.assertIn("Nội dung phác đồ điều trị.", text)

    def test_mobile_chunking(self):
        dist = MobileZvecDistributor(max_chunk_chars=200)
        doc = Document(
            id="mobile_test",
            title="PrEP Guideline",
            source="CDC",
            doc_type=DocType.GUIDELINE,
            content=(
                "# Khái niệm\n\nPrEP là dự phòng trước phơi nhiễm HIV.\n\n"
                "# Đối tượng sử dụng\n\nNgười có nguy cơ cao lây nhiễm HIV qua đường tình dục."
            ),
        )
        chunks = dist.chunk_document(doc)
        self.assertGreaterEqual(len(chunks), 2)
        self.assertEqual(chunks[0].heading, "Khái niệm")
        self.assertEqual(chunks[1].heading, "Đối tượng sử dụng")


    def test_sync_to_seed_content(self):
        with tempfile.TemporaryDirectory() as tmp_in, tempfile.TemporaryDirectory() as tmp_seed:
            in_dir = Path(tmp_in)
            seed_dir = Path(tmp_seed)
            (in_dir / "doc1.md").write_text("# Doc 1", encoding="utf-8")
            (in_dir / "doc2.md").write_text("# Doc 2", encoding="utf-8")

            dist = BackendCorpusDistributor()
            count = dist.sync_to_seed_content(in_dir, seed_dir)
            self.assertEqual(count, 2)
            self.assertTrue((seed_dir / "doc1.md").exists())
            self.assertTrue((seed_dir / "doc2.md").exists())

    def test_generate_migration_sql(self):
        with tempfile.TemporaryDirectory() as tmp_in, tempfile.TemporaryDirectory() as tmp_out:
            in_dir = Path(tmp_in)
            sql_file = Path(tmp_out) / "0004_seed_corpus.sql"
            (in_dir / "prep-test.md").write_text(
                "---\ntitle: PrEP Test\nlanguage: vi\ndoc_type: guideline\n---\n\nNội dung bài viết về PrEP.",
                encoding="utf-8",
            )

            dist = BackendCorpusDistributor()
            out = dist.generate_migration_sql(in_dir, sql_file)
            self.assertTrue(out.exists())
            sql = out.read_text(encoding="utf-8")
            self.assertIn("-- +goose Up", sql)
            self.assertIn("INSERT INTO corpus_documents", sql)
            self.assertIn("INSERT INTO corpus_chunks", sql)
            self.assertIn("PrEP Test", sql)
            self.assertIn("Nội dung bài viết về PrEP.", sql)
            self.assertIn("-- +goose Down", sql)

    def test_sqlite_corpus_distributor(self):
        with tempfile.TemporaryDirectory() as tmp_in, tempfile.TemporaryDirectory() as tmp_out:
            in_dir = Path(tmp_in)
            db_file = Path(tmp_out) / "test_corpus.sqlite"
            (in_dir / "prep-sqlite.md").write_text(
                "---\ntitle: PrEP Testing\nlanguage: vi\ndoc_type: guideline\n---\n\n# Chỉ định\n\nPrEP chỉ định cho người nguy cơ cao.\n\n# Chống chỉ định\n\nNgười nhiễm HIV hoặc suy thận nặng.",
                encoding="utf-8",
            )

            dist = SqliteCorpusDistributor()
            docs, chunks = dist.export_database(in_dir, db_file)
            self.assertEqual(docs, 1)
            self.assertEqual(chunks, 2)
            self.assertTrue(db_file.exists())

            # Verify tables
            conn = sqlite3.connect(str(db_file))
            doc_row = conn.execute("SELECT id, title, doc_type FROM documents;").fetchone()
            self.assertIsNotNone(doc_row)
            self.assertEqual(doc_row[1], "PrEP Testing")
            self.assertEqual(doc_row[2], "guideline")

            chunk_rows = conn.execute("SELECT heading, content FROM chunks ORDER BY chunk_index;").fetchall()
            self.assertEqual(len(chunk_rows), 2)
            self.assertEqual(chunk_rows[0][0], "Chỉ định")
            self.assertEqual(chunk_rows[1][0], "Chống chỉ định")
            conn.close()

    def test_sparse_vector_computation(self):
        text = "Hướng dẫn điều trị PrEP"
        indices, values = compute_sparse_vector(text)
        self.assertGreater(len(indices), 0)
        self.assertEqual(len(indices), len(values))
        # Ensure indices are strictly ascending
        self.assertEqual(indices, sorted(indices))
        # Diacritic folding check
        self.assertEqual(fold_vietnamese("điều trị"), "dieu tri")


if __name__ == "__main__":
    unittest.main()
