import tempfile
import unittest
from pathlib import Path

from pipeline.zvec_validation import assert_zvec_version_consistency


class TestZvecVersionConsistency(unittest.TestCase):
    def test_all_pipeline_and_flutter_versions_must_match(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            pipeline_root = root / "data-pipeline"
            flutter_root = root / "flutter"
            pipeline_root.mkdir()
            flutter_root.mkdir()
            self._write_project_versions(pipeline_root, flutter_root, "0.8.0")

            version = assert_zvec_version_consistency(
                pipeline_root,
                flutter_root,
                python_version="0.8.0",
                python_native_version="0.8.0",
            )

            self.assertEqual(version, "0.8.0")

    def test_installed_python_version_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            pipeline_root = root / "data-pipeline"
            flutter_root = root / "flutter"
            pipeline_root.mkdir()
            flutter_root.mkdir()
            self._write_project_versions(pipeline_root, flutter_root, "0.8.0")

            with self.assertRaisesRegex(
                RuntimeError,
                "installed Python package=0.8.1",
            ):
                assert_zvec_version_consistency(
                    pipeline_root,
                    flutter_root,
                    python_version="0.8.1",
                    python_native_version="0.8.0",
                )

    def test_locked_python_version_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            pipeline_root = root / "data-pipeline"
            flutter_root = root / "flutter"
            pipeline_root.mkdir()
            flutter_root.mkdir()
            self._write_project_versions(pipeline_root, flutter_root, "0.8.0")
            (pipeline_root / "uv.lock").write_text(
                '[[package]]\nname = "zvec"\nversion = "0.8.1"\n',
                encoding="utf-8",
            )

            with self.assertRaisesRegex(RuntimeError, "uv.lock=0.8.1"):
                assert_zvec_version_consistency(
                    pipeline_root,
                    flutter_root,
                    python_version="0.8.0",
                    python_native_version="0.8.0",
                )

    def test_python_native_runtime_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            pipeline_root = root / "data-pipeline"
            flutter_root = root / "flutter"
            pipeline_root.mkdir()
            flutter_root.mkdir()
            self._write_project_versions(pipeline_root, flutter_root, "0.8.0")

            with self.assertRaisesRegex(
                RuntimeError,
                "Python native runtime=0.8.1",
            ):
                assert_zvec_version_consistency(
                    pipeline_root,
                    flutter_root,
                    python_version="0.8.0",
                    python_native_version="0.8.1",
                )

    @staticmethod
    def _write_project_versions(pipeline_root, flutter_root, version):
        (pipeline_root / "pyproject.toml").write_text(
            f'[project]\ndependencies = ["zvec=={version}"]\n',
            encoding="utf-8",
        )
        (pipeline_root / "uv.lock").write_text(
            f'[[package]]\nname = "zvec"\nversion = "{version}"\n',
            encoding="utf-8",
        )
        (pipeline_root / "environment-intel.yml").write_text(
            f"dependencies:\n  - pip:\n      - zvec=={version}\n",
            encoding="utf-8",
        )
        (flutter_root / "pubspec.yaml").write_text(
            f"dependencies:\n  zvec: {version}\n",
            encoding="utf-8",
        )
        (flutter_root / "pubspec.lock").write_text(
            "packages:\n"
            "  zvec:\n"
            "    dependency: direct main\n"
            "    description:\n"
            "      name: zvec\n"
            "    source: hosted\n"
            f'    version: "{version}"\n',
            encoding="utf-8",
        )