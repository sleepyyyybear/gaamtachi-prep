from __future__ import annotations

from pathlib import Path


PORTABLE_INDEX_ALIGNMENT_BYTES = 16 * 1024


def assert_portable_index_alignment(collection_path: Path) -> None:
    collection_path = Path(collection_path)
    index_files = sorted(collection_path.rglob("embedding.index.*.proxima"))
    if not index_files:
        raise RuntimeError(f"No HNSW vector index files found in {collection_path}")

    misaligned = [
        (path, path.stat().st_size)
        for path in index_files
        if path.stat().st_size == 0
        or path.stat().st_size % PORTABLE_INDEX_ALIGNMENT_BYTES != 0
    ]
    if misaligned:
        details = ", ".join(
            f"{path.relative_to(collection_path)}={size} bytes"
            for path, size in misaligned
        )
        raise RuntimeError(
            "Zvec HNSW index files must be nonempty and aligned to "
            f"{PORTABLE_INDEX_ALIGNMENT_BYTES} bytes for 16 KiB-page devices: "
            f"{details}"
        )