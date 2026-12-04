from __future__ import annotations

import importlib.metadata
import re
import subprocess
import sys
import tomllib
from pathlib import Path


def assert_zvec_version_consistency(
    pipeline_root: Path,
    flutter_root: Path,
    *,
    python_version: str | None = None,
    python_native_version: str | None = None,
) -> str:
    pipeline_root = Path(pipeline_root)
    flutter_root = Path(flutter_root)
    if python_version is None:
        python_version = importlib.metadata.version("zvec")
    if python_native_version is None:
        import zvec

        python_native_version = zvec.version("zvec")

    pyproject = tomllib.loads(
        (pipeline_root / "pyproject.toml").read_text(encoding="utf-8")
    )
    python_requirement = next(
        (
            dependency
            for dependency in pyproject["project"]["dependencies"]
            if dependency.lower().startswith("zvec")
        ),
        None,
    )
    requirement_match = re.fullmatch(
        r"zvec\s*==\s*([^\s;]+)", python_requirement or ""
    )
    if requirement_match is None:
        raise RuntimeError(
            "data-pipeline must pin zvec to an exact version in pyproject.toml"
        )
    pyproject_version = requirement_match.group(1)

    uv_lock = tomllib.loads((pipeline_root / "uv.lock").read_text(encoding="utf-8"))
    uv_package = next(
        (package for package in uv_lock["package"] if package["name"] == "zvec"),
        None,
    )
    if uv_package is None:
        raise RuntimeError("uv.lock does not contain the zvec package")
    uv_version = uv_package["version"]

    environment_text = (pipeline_root / "environment-intel.yml").read_text(
        encoding="utf-8"
    )
    environment_match = re.search(
        r"(?m)^\s*-\s*zvec==([^\s#]+)\s*$", environment_text
    )
    if environment_match is None:
        raise RuntimeError("environment-intel.yml must pin zvec to an exact version")
    environment_version = environment_match.group(1)

    pubspec_text = (flutter_root / "pubspec.yaml").read_text(encoding="utf-8")
    pubspec_match = re.search(r"(?m)^\s+zvec:\s*([^\s#]+)\s*$", pubspec_text)
    if pubspec_match is None or pubspec_match.group(1).startswith(
        ("^", ">", "<", "~")
    ):
        raise RuntimeError("Flutter pubspec.yaml must pin zvec to an exact version")
    pubspec_version = pubspec_match.group(1)

    lock_text = (flutter_root / "pubspec.lock").read_text(encoding="utf-8")
    lock_match = re.search(
        r"(?ms)^  zvec:\n(.*?)(?=^  \S|\Z)",
        lock_text,
    )
    locked_version_match = (
        re.search(r"(?m)^    version:\s*[\"']?([^\"'\s]+)", lock_match.group(1))
        if lock_match
        else None
    )
    if locked_version_match is None:
        raise RuntimeError("pubspec.lock does not contain a locked zvec version")
    flutter_lock_version = locked_version_match.group(1)

    versions = {
        "installed Python package": python_version,
        "Python native runtime": python_native_version,
        "pyproject.toml": pyproject_version,
        "uv.lock": uv_version,
        "environment-intel.yml": environment_version,
        "Flutter pubspec.yaml": pubspec_version,
        "Flutter pubspec.lock": flutter_lock_version,
    }
    if len(set(versions.values())) != 1:
        detail = ", ".join(
            f"{source}={version}" for source, version in versions.items()
        )
        raise RuntimeError(
            f"Zvec version mismatch across pipeline and Flutter: {detail}"
        )
    return python_version


def validate_collection_with_flutter(
    collection_path: Path,
    flutter_root: Path,
    expected_version: str,
) -> None:
    result = subprocess.run(
        ["dart", "run", "tool/check_zvec_index.dart", str(collection_path)],
        cwd=flutter_root,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        check=False,
    )
    output = result.stdout
    if output:
        sys.stdout.write(output)
    if result.returncode != 0:
        raise RuntimeError(
            f"Flutter Zvec index validation failed with exit code {result.returncode}"
        )

    runtime_match = re.search(
        r"(?m)^Zvec runtime version:\s*v?([0-9][A-Za-z0-9.+-]*)\s*$",
        output,
    )
    if runtime_match is None:
        raise RuntimeError(
            "Flutter index checker did not report its Zvec runtime version"
        )
    runtime_version = runtime_match.group(1)
    if runtime_version != expected_version:
        raise RuntimeError(
            f"Zvec runtime mismatch: Python pipeline={expected_version}, "
            f"Flutter native runtime={runtime_version}"
        )
    print(
        f"Zvec runtime versions match: Python and Flutter both use {expected_version}."
    )