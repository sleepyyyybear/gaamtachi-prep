import hashlib
import json
import math
import os
import sqlite3
import tarfile
import tempfile
import unittest
from argparse import Namespace
from pathlib import Path
from unittest.mock import patch

from pipeline.cli import cmd_export_mobile
from pipeline.distributors.backend_corpus import BackendCorpusDistributor
from pipeline.distributors.mobile_zvec import (
    MobileZvecDistributor,
    format_embedding_document,
    package_zvec_bundle,
)
from pipeline.distributors.sqlite_corpus import (
    SqliteCorpusDistributor,
    compute_sparse_vector,
    fold_vietnamese,
    tokenize_sparse,
)
from pipeline.models import Chunk, DocType, Document, PermissionStatus
from pipeline.portable_zvec import ensure_portable_zvec_writer


class TestDistributors(unittest.TestCase):
    def test_mobile_embedding_document_uses_title_and_heading(self):
        self.assertEqual(
            format_embedding_document("CDC Guidance", "Indications", "PrEP is recommended."),
            "title: CDC Guidance | text: Indications\nPrEP is recommended.",
        )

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

    def test_mobile_zvec_collection_builds_with_installed_api(self):
        ensure_portable_zvec_writer(Path(__file__).resolve().parents[1])
        with tempfile.TemporaryDirectory() as tmp_dir:
            collection = Path(tmp_dir) / "knowledge_corpus.zvec"
            chunks = [
                Chunk(
                    id=f"mobile_test_c{idx}",
                    doc_id=f"mobile_test_{idx}",
                    chunk_index=0,
                    title=f"PrEP Guideline {idx}",
                    source="CDC",
                    heading="Indications",
                    content=f"PrEP is recommended for people at increased risk of HIV, guide {idx}.",
                )
                for idx in range(2)
            ]

            MobileZvecDistributor().build_zvec_collection(
                chunks, collection, embeddings=[[0.1] * 768, [0.2] * 768]
            )

            import zvec

            self.assertTrue((collection / "manifest.3").is_file())
            reopened = zvec.open(str(collection), zvec.CollectionOption(read_only=True))
            try:
                hits = reopened.query(
                    zvec.Query(
                        field_name="content",
                        fts=zvec.Fts(match_string="PrEP"),
                    ),
                    topk=2,
                )
                self.assertEqual(len(hits), 2)
                self.assertTrue(
                    all(math.isfinite(hit.score) and hit.score > 0 for hit in hits)
                )
            finally:
                reopened.close()

    def test_mobile_export_runs_flutter_checker_on_extracted_bundle(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            input_dir = root / "input"
            input_dir.mkdir()
            (input_dir / "guide.md").write_text(
                "# PrEP Guide\n\nPrEP is recommended for people at increased risk of HIV.",
                encoding="utf-8",
            )
            bundle = root / "knowledge_corpus.zvec.bundle"
            args = Namespace(input_dir=str(input_dir), out_file=str(bundle))

            def validate_extracted_bundle(collection_path, flutter_root, version):
                self.assertTrue(collection_path.is_dir())
                self.assertTrue((collection_path / "manifest.3").is_file())
                self.assertEqual(version, "0.8.0")
                self.assertTrue(bundle.is_file())

            with (
                patch("pipeline.cli.assert_zvec_version_consistency", return_value="0.8.0"),
                patch(
                    "pipeline.cli.validate_collection_with_flutter",
                    side_effect=validate_extracted_bundle,
                ) as flutter_check,
                patch.object(
                    MobileZvecDistributor,
                    "embed_texts",
                    return_value=[[0.1] * 768],
                ),
            ):
                cmd_export_mobile(args)

            flutter_check.assert_called_once()
            self.assertTrue(bundle.with_name(bundle.name + ".sha256").is_file())

    def test_mobile_export_can_defer_flutter_check_to_run_wrapper(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            input_dir = root / "input"
            input_dir.mkdir()
            (input_dir / "guide.md").write_text(
                "# PrEP Guide\n\nPrEP is recommended for people at increased risk of HIV.",
                encoding="utf-8",
            )
            args = Namespace(
                input_dir=str(input_dir),
                out_file=str(root / "knowledge_corpus.zvec.bundle"),
            )

            with (
                patch.dict(os.environ, {"PIPELINE_SKIP_FLUTTER_ZVEC_CHECK": "1"}),
                patch(
                    "pipeline.cli.assert_zvec_version_consistency",
                    return_value="0.8.0",
                ),
                patch("pipeline.cli.validate_collection_with_flutter") as flutter_check,
                patch.object(
                    MobileZvecDistributor,
                    "embed_texts",
                    return_value=[[0.1] * 768],
                ),
            ):
                cmd_export_mobile(args)

            flutter_check.assert_not_called()

    def test_mobile_zvec_bundle_is_reproducible_and_excludes_macos_sidecars(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            collection = root / "collection"
            collection.mkdir()
            (collection / "0").mkdir()
            (collection / "manifest.3").write_text("zvec manifest", encoding="utf-8")
            (collection / "0" / "scalar.0.ipc").write_bytes(b"scalar data")
            (collection / "0" / "embedding.index.4.proxima").write_bytes(
                bytes(16 * 1024)
            )
            (collection / "._metadata").write_bytes(b"macOS sidecar")

            bundle = root / "knowledge_corpus.zvec.bundle"
            first = package_zvec_bundle(collection, bundle).read_bytes()
            second = package_zvec_bundle(collection, bundle).read_bytes()

            self.assertEqual(first, second)
            expected_hash = hashlib.sha256(first).hexdigest()
            self.assertEqual(
                (root / "knowledge_corpus.zvec.bundle.sha256").read_text(encoding="ascii").strip(),
                expected_hash,
            )
            with tarfile.open(bundle, "r:gz") as archive:
                names = archive.getnames()
                self.assertIn("knowledge_corpus.zvec/manifest.3", names)
                self.assertIn("knowledge_corpus.zvec/0/scalar.0.ipc", names)
                self.assertIn("knowledge_corpus.bundle.json", names)
                self.assertFalse(any("._" in name for name in names))
                metadata = json.load(archive.extractfile("knowledge_corpus.bundle.json"))
                self.assertEqual(metadata["embedding_model_id"], "google/embeddinggemma-2")
                self.assertEqual(metadata["embedding_dims"], 768)

    def test_mobile_zvec_bundle_rejects_incomplete_collection(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            collection = Path(tmp_dir) / "collection"
            collection.mkdir()
            with self.assertRaises(ValueError):
                package_zvec_bundle(collection, Path(tmp_dir) / "bundle.tar.gz")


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

    def test_qdrant_index_uses_embeddinggemma_document_format(self):
        with tempfile.TemporaryDirectory() as tmp_in, tempfile.TemporaryDirectory() as tmp_out:
            in_dir = Path(tmp_in)
            db_file = Path(tmp_out) / "test_corpus.sqlite"
            (in_dir / "prep-qdrant.md").write_text(
                "---\ntitle: PrEP Testing\nlanguage: vi\ndoc_type: guideline\n---\n\n"
                "# Indications\n\nPrEP is recommended for people at increased risk of HIV.",
                encoding="utf-8",
            )
            distributor = SqliteCorpusDistributor()
            distributor.export_database(in_dir, db_file)

            with patch("pipeline.distributors.mobile_zvec.MobileZvecDistributor") as mobile_dist:
                mobile_dist.return_value.embed_texts.return_value = [[0.1] * 768]
                with patch("urllib.request.urlopen") as urlopen:
                    urlopen.return_value.__enter__.return_value.status = 200
                    self.assertEqual(distributor.index_to_qdrant(db_file), 1)

            mobile_dist.return_value.embed_texts.assert_called_once_with(
                [
                    "title: PrEP Testing | text: Indications\n"
                    "PrEP is recommended for people at increased risk of HIV."
                ],
                batch_size=32,
            )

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
