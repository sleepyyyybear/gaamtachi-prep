import os
from pathlib import Path
import subprocess
import tempfile
import unittest


DATA_PIPELINE = Path(__file__).resolve().parents[1]
RUNNER = DATA_PIPELINE / "run-backend-sync-in-conda.sh"


class TestBackendSyncCondaRunner(unittest.TestCase):
    def setUp(self):
        self.temporary_directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary_directory.cleanup)
        self.root = Path(self.temporary_directory.name)
        self.bin_directory = self.root / "bin"
        self.bin_directory.mkdir()
        self.corpus_directory = self.root / "corpus"
        self.corpus_directory.mkdir()
        self.arguments_file = self.root / "conda-arguments.txt"
        conda = self.bin_directory / "conda"
        conda.write_text(
            "#!/usr/bin/env bash\n"
            "printf '%s\\n' \"$@\" >> \"$CONDA_ARGUMENTS_FILE\"\n",
            encoding="utf-8",
        )
        conda.chmod(0o755)
        self.environment = {
            **os.environ,
            "PATH": f"{self.bin_directory}:{os.environ['PATH']}",
            "CONDA_ARGUMENTS_FILE": str(self.arguments_file),
            "DATABASE_URL": "mysql://app:secret@localhost/advisor",
            "DATABASE_ADMIN_URL": "mysql://root:secret@localhost/",
        }

    def run_runner(self, *arguments, **environment):
        return subprocess.run(
            [str(RUNNER), "--corpus-dir", str(self.corpus_directory), *arguments],
            cwd=DATA_PIPELINE,
            env={**self.environment, **environment},
            text=True,
            capture_output=True,
            check=False,
        )

    def test_runs_backend_sync_in_selected_conda_environment(self):
        result = self.run_runner("--conda-env", "pipeline-test", "--", "--force-reembed")

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.arguments_file.read_text(encoding="utf-8").splitlines(),
            [
                "run",
                "--no-capture-output",
                "--name",
                "pipeline-test",
                "gamatachi-pipeline",
                "backend-sync",
                "--input-dir",
                str(self.corpus_directory),
                "--force-reembed",
            ],
        )

    def test_env_file_is_loaded_in_conda_process(self):
        env_file = self.root / "backend.env"
        env_file.write_text(
            "DATABASE_URL=mysql://app:secret@localhost/advisor\n"
            "DATABASE_ADMIN_URL=mysql://root:secret@localhost/\n",
            encoding="utf-8",
        )

        result = self.run_runner("--env-file", str(env_file))

        self.assertEqual(result.returncode, 0, result.stderr)
        arguments = self.arguments_file.read_text(encoding="utf-8")
        self.assertIn("--name\ngamatachi-data-pipeline-intel\npython\n-c\n", arguments)
        self.assertIn("load_dotenv(env_file, override=False)", arguments)
        self.assertIn(f"{env_file}\n{self.corpus_directory}", arguments)
        self.assertNotIn("secret", arguments)

    def test_requires_database_configuration_and_valid_corpus_directory(self):
        environment = dict(self.environment)
        environment.pop("DATABASE_URL")
        result = subprocess.run(
            [str(RUNNER), "--corpus-dir", str(self.corpus_directory)],
            cwd=DATA_PIPELINE,
            env=environment,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("DATABASE_URL is required", result.stderr)
        self.assertFalse(self.arguments_file.exists())

        missing = self.run_runner("--corpus-dir", str(self.root / "missing"))
        self.assertEqual(missing.returncode, 2)
        self.assertIn("Corpus directory does not exist", missing.stderr)

    def test_conda_environment_installs_backend_sync_extra(self):
        environment_file = (DATA_PIPELINE / "environment-intel.yml").read_text(encoding="utf-8")
        project_file = (DATA_PIPELINE / "pyproject.toml").read_text(encoding="utf-8")

        self.assertIn("  - cryptography\n", environment_file)
        self.assertIn("- -e .[backend-sync]", environment_file)
        self.assertIn('"python-dotenv>=1.0.1"', project_file)


if __name__ == "__main__":
    unittest.main()