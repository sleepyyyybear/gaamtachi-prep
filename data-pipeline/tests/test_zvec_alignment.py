import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from pipeline.zvec_alignment import assert_portable_index_alignment
from pipeline.portable_zvec import main as portable_zvec_main


class TestZvecIndexAlignment(unittest.TestCase):
    def test_accepts_index_file_aligned_to_16_kib(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            collection = Path(tmp_dir)
            index = collection / "0" / "embedding.index.4.proxima"
            index.parent.mkdir()
            index.write_bytes(bytes(16 * 1024))

            assert_portable_index_alignment(collection)

    def test_rejects_index_file_aligned_only_to_4_kib(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            collection = Path(tmp_dir)
            index = collection / "0" / "embedding.index.4.proxima"
            index.parent.mkdir()
            index.write_bytes(bytes(4 * 1024))

            with self.assertRaisesRegex(RuntimeError, "16 KiB-page devices"):
                assert_portable_index_alignment(collection)

    def test_requires_an_hnsw_index_file(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            with self.assertRaisesRegex(RuntimeError, "No HNSW vector index files"):
                assert_portable_index_alignment(Path(tmp_dir))

    @patch("pipeline.portable_zvec.ensure_portable_zvec_writer")
    def test_portable_writer_command_uses_pipeline_root(self, ensure_writer):
        portable_zvec_main()

        ensure_writer.assert_called_once_with(Path(__file__).resolve().parents[1])


if __name__ == "__main__":
    unittest.main()