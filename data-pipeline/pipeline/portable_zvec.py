from __future__ import annotations

import importlib.metadata
import importlib.util
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path


ZVEC_VERSION = "0.8.0"
PORTABLE_INDEX_ALIGNMENT_BYTES = 16 * 1024
ZVEC_REPOSITORY = "https://github.com/alibaba/zvec.git"


def ensure_portable_zvec_writer(pipeline_root: Path) -> None:
    """Install the pinned Zvec writer with portable 16 KiB HNSW alignment."""
    package_version = importlib.metadata.version("zvec")
    installed_alignment = _installed_alignment()
    if package_version != ZVEC_VERSION and not (
        package_version == "0.8.1.dev0"
        and installed_alignment == PORTABLE_INDEX_ALIGNMENT_BYTES
    ):
        raise RuntimeError(
            f"Portable Zvec writer requires Python zvec {ZVEC_VERSION}, "
            f"found {package_version}"
        )

    if (
        package_version == ZVEC_VERSION
        and installed_alignment == PORTABLE_INDEX_ALIGNMENT_BYTES
    ):
        return
    if "zvec" in sys.modules:
        raise RuntimeError(
            "The unpatched Zvec library was imported before the portable writer "
            "was installed; start a fresh pipeline process and retry"
        )

    pipeline_root = Path(pipeline_root).resolve()
    build_name = (
        f"{sys.platform}-{platform.machine()}-"
        f"{sys.implementation.cache_tag}"
    )
    build_root = pipeline_root / ".zvec-portable-build" / build_name
    source_dir = build_root / "zvec"
    build_root.mkdir(parents=True, exist_ok=True)

    if not source_dir.exists():
        subprocess.run(
            [
                "git",
                "clone",
                "--depth",
                "1",
                "--branch",
                f"v{ZVEC_VERSION}",
                ZVEC_REPOSITORY,
                str(source_dir),
            ],
            check=True,
        )
    if not (source_dir / "pyproject.toml").is_file():
        raise RuntimeError(
            f"Cached Zvec source is incomplete; remove {source_dir} and retry"
        )
    submodule_status = subprocess.run(
        ["git", "submodule", "status", "--recursive"],
        cwd=source_dir,
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    incomplete_submodules = [
        line.split()[1]
        for line in submodule_status.splitlines()
        if line.startswith("-") and len(line.split()) > 1
    ]
    if incomplete_submodules:
        subprocess.run(
            [
                "git",
                "submodule",
                "deinit",
                "--force",
                "--",
                *incomplete_submodules,
            ],
            cwd=source_dir,
            check=True,
        )
    subprocess.run(
        [
            "git",
            "submodule",
            "update",
            "--init",
            "--recursive",
            "--force",
            "--jobs",
            "4",
        ],
        cwd=source_dir,
        check=True,
    )

    marker = source_dir / "python" / "zvec" / "portable_index_alignment.py"
    if not marker.is_file():
        patch_file = pipeline_root / "patches" / "zvec-0.8.0-portable-alignment.patch"
        patch_for_apply = build_root / patch_file.name
        patch_text = patch_file.read_text(encoding="utf-8")
        if not patch_text.endswith("\n"):
            patch_text += "\n"
        patch_for_apply.write_text(patch_text, encoding="utf-8")
        subprocess.run(
            ["git", "apply", "--check", str(patch_for_apply)],
            cwd=source_dir,
            check=True,
        )
        subprocess.run(
            ["git", "apply", str(patch_for_apply)],
            cwd=source_dir,
            check=True,
        )

    install_command = _install_command(source_dir)
    install_environment = os.environ.copy()
    install_environment["SETUPTOOLS_SCM_PRETEND_VERSION_FOR_ZVEC"] = ZVEC_VERSION
    install_environment["CMAKE_GENERATOR"] = "Unix Makefiles"
    install_environment["CMAKE_BUILD_PARALLEL_LEVEL"] = str(
        min(os.cpu_count() or 4, 8)
    )
    cmake_cache = source_dir / "build" / "CMakeCache.txt"
    if cmake_cache.is_file():
        cached_generator = re.search(
            r"(?m)^CMAKE_GENERATOR:INTERNAL=(.+)$",
            cmake_cache.read_text(encoding="utf-8", errors="replace"),
        )
        if cached_generator and cached_generator.group(1) != "Unix Makefiles":
            shutil.rmtree(source_dir / "build")
    subprocess.run(
        install_command,
        cwd=source_dir,
        env=install_environment,
        check=True,
    )

    installed_version = importlib.metadata.version("zvec")
    if installed_version != ZVEC_VERSION:
        raise RuntimeError(
            f"The patched Python Zvec package has version {installed_version}; "
            f"expected {ZVEC_VERSION}"
        )
    installed_alignment = _installed_alignment()
    if installed_alignment != PORTABLE_INDEX_ALIGNMENT_BYTES:
        raise RuntimeError(
            "The built Python Zvec package does not advertise the expected "
            f"{PORTABLE_INDEX_ALIGNMENT_BYTES}-byte writer alignment"
        )


def main() -> None:
    pipeline_root = Path(__file__).resolve().parents[1]
    ensure_portable_zvec_writer(pipeline_root)
    print(
        f"Python Zvec {ZVEC_VERSION} is ready with "
        f"{PORTABLE_INDEX_ALIGNMENT_BYTES}-byte portable index alignment."
    )


def _installed_alignment() -> int | None:
    package_spec = importlib.util.find_spec("zvec")
    if package_spec is None or not package_spec.submodule_search_locations:
        return None

    marker = Path(next(iter(package_spec.submodule_search_locations)))
    marker /= "portable_index_alignment.py"
    if not marker.is_file():
        return None

    match = re.fullmatch(
        r"PORTABLE_INDEX_ALIGNMENT_BYTES\s*=\s*(\d+)"
        r"(?:\s*\*\s*(\d+))?\s*",
        marker.read_text(encoding="utf-8"),
    )
    if match is None:
        return None
    value = int(match.group(1))
    return value * int(match.group(2)) if match.group(2) else value


def _install_command(source_dir: Path) -> list[str]:
    if importlib.util.find_spec("pip") is not None:
        return [
            sys.executable,
            "-m",
            "pip",
            "install",
            "--no-deps",
            "--force-reinstall",
            str(source_dir),
        ]
    uv = shutil.which("uv")
    if uv:
        return [
            uv,
            "pip",
            "install",
            "--python",
            sys.executable,
            "--no-deps",
            "--reinstall",
            str(source_dir),
        ]
    raise RuntimeError(
        "Building the portable Zvec writer requires pip or uv in the pipeline environment"
    )


if __name__ == "__main__":
    main()