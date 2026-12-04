import os
import subprocess
import tempfile
import unittest
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / "run-in-uv.sh"


class TestRunInUv(unittest.TestCase):
    def test_export_mobile_runs_dart_checker_on_requested_bundle(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            uv_log = root / "uv.log"
            dart_log = root / "dart.log"
            bin_dir = self._fake_commands(root, uv_log, dart_log)
            bundle = root / "custom mobile bundle.tar.gz"

            result = subprocess.run(
                [
                    "bash",
                    str(SCRIPT),
                    "export-mobile",
                    "--out-file",
                    str(bundle),
                ],
                cwd=SCRIPT.parent,
                env=self._environment(bin_dir, uv_log, dart_log),
                capture_output=True,
                text=True,
                check=False,
            )

            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(
                uv_log.read_text(encoding="utf-8").splitlines(),
                [
                    "skip=1",
                    "run",
                    "--locked",
                    "gamatachi-pipeline",
                    "export-mobile",
                    "--out-file",
                    str(bundle),
                ],
            )
            self.assertEqual(
                dart_log.read_text(encoding="utf-8").splitlines(),
                ["run", "tool/check_zvec_index.dart", str(bundle)],
            )

    def test_seed_all_custom_mobile_bundle_is_checked(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            uv_log = root / "uv.log"
            dart_log = root / "dart.log"
            bin_dir = self._fake_commands(root, uv_log, dart_log)
            bundle = root / "seed-all.bundle"

            result = subprocess.run(
                ["bash", str(SCRIPT), "seed-all", "--mobile-zvec", str(bundle)],
                cwd=SCRIPT.parent,
                env=self._environment(bin_dir, uv_log, dart_log),
                capture_output=True,
                text=True,
                check=False,
            )

            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(
                dart_log.read_text(encoding="utf-8").splitlines(),
                ["run", "tool/check_zvec_index.dart", str(bundle)],
            )

    def test_non_mobile_command_does_not_run_dart_checker(self):
        with tempfile.TemporaryDirectory() as tmp_dir:
            root = Path(tmp_dir)
            uv_log = root / "uv.log"
            dart_log = root / "dart.log"
            bin_dir = self._fake_commands(root, uv_log, dart_log)

            result = subprocess.run(
                ["bash", str(SCRIPT), "export-sqlite"],
                cwd=SCRIPT.parent,
                env=self._environment(bin_dir, uv_log, dart_log),
                capture_output=True,
                text=True,
                check=False,
            )

            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse(dart_log.exists())
            self.assertEqual(
                uv_log.read_text(encoding="utf-8").splitlines(),
                ["skip=", "run", "--locked", "gamatachi-pipeline", "export-sqlite"],
            )

    @staticmethod
    def _fake_commands(root, uv_log, dart_log):
        bin_dir = root / "bin"
        bin_dir.mkdir()
        uv = bin_dir / "uv"
        uv.write_text(
            '#!/bin/sh\nprintf "%s\\n" "skip=${PIPELINE_SKIP_FLUTTER_ZVEC_CHECK:-}" "$@" > "$UV_LOG"\n',
            encoding="utf-8",
        )
        dart = bin_dir / "dart"
        dart.write_text(
            '#!/bin/sh\nprintf "%s\\n" "$@" > "$DART_LOG"\n',
            encoding="utf-8",
        )
        uv.chmod(0o755)
        dart.chmod(0o755)
        return bin_dir

    @staticmethod
    def _environment(bin_dir, uv_log, dart_log):
        environment = os.environ.copy()
        environment["PATH"] = f"{bin_dir}{os.pathsep}{environment['PATH']}"
        environment["UV_LOG"] = str(uv_log)
        environment["DART_LOG"] = str(dart_log)
        return environment


if __name__ == "__main__":
    unittest.main()