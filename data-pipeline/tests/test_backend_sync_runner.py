import os
from pathlib import Path
import subprocess
import tempfile
import unittest


DATA_PIPELINE = Path(__file__).resolve().parents[1]
RUNNER = DATA_PIPELINE / "run-backend-sync-in-docker.sh"


class TestBackendSyncRunner(unittest.TestCase):
    def setUp(self):
        self.temporary_directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary_directory.cleanup)
        self.root = Path(self.temporary_directory.name)
        self.bin_directory = self.root / "bin"
        self.bin_directory.mkdir()
        self.corpus_directory = self.root / "corpus"
        self.corpus_directory.mkdir()
        self.arguments_file = self.root / "uv-arguments.txt"
        self.docker_called_file = self.root / "docker-called"
        uv = self.bin_directory / "uv"
        uv.write_text(
            "#!/usr/bin/env bash\n"
            "printf '%s\\n' \"$@\" >> \"$UV_ARGUMENTS_FILE\"\n",
            encoding="utf-8",
        )
        uv.chmod(0o755)
        docker = self.bin_directory / "docker"
        docker.write_text(
            f"#!/usr/bin/env bash\ntouch '{self.docker_called_file}'\nexit 99\n",
            encoding="utf-8",
        )
        docker.chmod(0o755)
        self.environment = {
            **os.environ,
            "PATH": f"{self.bin_directory}:{os.environ['PATH']}",
            "UV_ARGUMENTS_FILE": str(self.arguments_file),
            "DATABASE_URL": "mysql://app:secret@mysql/advisor",
            "DATABASE_ADMIN_URL": "mysql://root:secret@mysql/",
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

    def test_runs_backend_sync_cli_without_invoking_docker(self):
        result = self.run_runner("--", "--force-reembed")

        self.assertEqual(result.returncode, 0, result.stderr)
        arguments = self.arguments_file.read_text(encoding="utf-8")
        self.assertEqual(
            arguments.splitlines(),
            [
                "run",
                "--locked",
                "--extra",
                "backend-sync",
                "gamatachi-pipeline",
                "backend-sync",
                "--input-dir",
                str(self.corpus_directory),
                "--force-reembed",
            ],
        )
        self.assertFalse(self.docker_called_file.exists())
        self.assertNotIn("secret", arguments)
        self.assertNotIn("secret", result.stdout + result.stderr)

    def test_env_file_is_passed_to_uv(self):
        env_file = self.root / "backend.env"
        env_file.write_text(
            "DATABASE_URL=mysql://app:secret@mysql/advisor\n"
            "DATABASE_ADMIN_URL=mysql://root:secret@mysql/\n",
            encoding="utf-8",
        )

        result = self.run_runner("--env-file", str(env_file))

        self.assertEqual(result.returncode, 0, result.stderr)
        arguments = self.arguments_file.read_text(encoding="utf-8")
        self.assertIn(f"--env-file\n{env_file}", arguments)
        self.assertIn("gamatachi-pipeline\nbackend-sync\n--input-dir", arguments)
        self.assertNotIn("secret", arguments)
        self.assertFalse(self.docker_called_file.exists())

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

    def test_dockerfile_defaults_to_backend_sync_mode(self):
        dockerfile = (DATA_PIPELINE / "Dockerfile.backend-sync").read_text(encoding="utf-8")
        self.assertIn('ENTRYPOINT ["python", "-m", "pipeline.cli"]', dockerfile)
        self.assertIn('CMD ["backend-sync", "--input-dir", "/data/curated"]', dockerfile)
        self.assertIn("--extra backend-sync", dockerfile)

    def test_compose_uses_python_job_and_gates_the_go_api(self):
        compose_path = DATA_PIPELINE.parent / "backend-go" / "deploy" / "docker-compose.yml"
        compose = compose_path.read_text(encoding="utf-8")

        self.assertIn("dockerfile: Dockerfile.backend-sync", compose)
        self.assertIn("image: gamatachi-backend-sync:local", compose)
        self.assertIn("backend-sync:\n", compose)
        self.assertIn("condition: service_completed_successfully", compose)
        self.assertEqual(compose.count("DATABASE_ADMIN_URL="), 1)
        self.assertNotRegex(compose, r"(?m)^\s+(migrate|initdb|seed):")


if __name__ == "__main__":
    unittest.main()