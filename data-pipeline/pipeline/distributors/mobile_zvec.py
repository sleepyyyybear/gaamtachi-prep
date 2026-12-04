from __future__ import annotations

import gzip
import hashlib
import io
import json
import logging
import os
from pathlib import Path
import tarfile
import tempfile
from typing import List, Optional

from ..models import Chunk, DocType, Document
from ..zvec_alignment import assert_portable_index_alignment

logger = logging.getLogger(__name__)

DEFAULT_EMBEDDING_MODEL = "google/embeddinggemma-2"
EMBEDDING_DIMS = 768
ZVEC_COLLECTION_NAME = "knowledge_corpus.zvec"
ZVEC_METADATA_NAME = "knowledge_corpus.bundle.json"


def format_embedding_document(title: str, heading: str, content: str) -> str:
    title = title.strip() or "none"
    text = "\n".join(part.strip() for part in (heading, content) if part.strip())
    return f"title: {title} | text: {text}"


def package_zvec_bundle(collection_dir: Path, bundle_path: Path) -> Path:
    """Packages a Zvec collection as a reproducible Flutter asset archive."""
    collection_dir = collection_dir.resolve()
    bundle_path = bundle_path.resolve()
    if not collection_dir.is_dir() or not (collection_dir / "manifest.3").is_file():
        raise ValueError(f"Not a complete Zvec collection: {collection_dir}")
    assert_portable_index_alignment(collection_dir)

    bundle_path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        prefix=f".{bundle_path.name}.", suffix=".tmp", dir=bundle_path.parent, delete=False
    ) as temporary:
        temporary_path = Path(temporary.name)

    try:
        with temporary_path.open("wb") as raw:
            with gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as compressed:
                with tarfile.open(fileobj=compressed, mode="w", format=tarfile.PAX_FORMAT) as archive:
                    root = tarfile.TarInfo(ZVEC_COLLECTION_NAME)
                    root.type = tarfile.DIRTYPE
                    root.mode = 0o755
                    root.mtime = 0
                    archive.addfile(root)

                    metadata = json.dumps(
                        {
                            "embedding_model_id": DEFAULT_EMBEDDING_MODEL,
                            "embedding_dims": EMBEDDING_DIMS,
                            "format_version": 1,
                        },
                        sort_keys=True,
                    ).encode("utf-8")
                    metadata_info = tarfile.TarInfo(ZVEC_METADATA_NAME)
                    metadata_info.type = tarfile.REGTYPE
                    metadata_info.mode = 0o644
                    metadata_info.mtime = 0
                    metadata_info.size = len(metadata)
                    archive.addfile(metadata_info, io.BytesIO(metadata))

                    for path in sorted(collection_dir.rglob("*"), key=lambda item: item.as_posix()):
                        if path.name.startswith("._") or path.name == ".DS_Store":
                            continue
                        if path.is_symlink():
                            raise ValueError(f"Zvec collections cannot contain symlinks: {path}")
                        relative = path.relative_to(collection_dir).as_posix()
                        info = tarfile.TarInfo(f"{ZVEC_COLLECTION_NAME}/{relative}")
                        info.mtime = 0
                        info.uid = 0
                        info.gid = 0
                        info.uname = ""
                        info.gname = ""
                        if path.is_dir():
                            info.type = tarfile.DIRTYPE
                            info.mode = 0o755
                            archive.addfile(info)
                        elif path.is_file():
                            info.type = tarfile.REGTYPE
                            info.mode = 0o644
                            info.size = path.stat().st_size
                            with path.open("rb") as source:
                                archive.addfile(info, source)
                        else:
                            raise ValueError(f"Unsupported Zvec collection entry: {path}")
        os.replace(temporary_path, bundle_path)
    finally:
        if temporary_path.exists():
            temporary_path.unlink()

    digest = hashlib.sha256(bundle_path.read_bytes()).hexdigest()
    checksum_path = bundle_path.with_name(f"{bundle_path.name}.sha256")
    checksum_path.write_text(f"{digest}\n", encoding="ascii")
    return bundle_path


class MobileZvecDistributor:
    """Precomputes offline RAG knowledge base for mobile Flutter app into Zvec.

    Produces knowledge_corpus.zvec with:
    - 768-dimensional dense EmbeddingGemma 2 vector embeddings (HNSW indexed)
    - Full-text BM25 index on content
    - Scalar metadata fields (title, source, heading, category, doc_id)
    """

    def __init__(
        self,
        model_name: str = DEFAULT_EMBEDDING_MODEL,
        device: Optional[str] = None,
        max_chunk_chars: int = 1500,
        chunk_overlap: int = 150,
    ):
        self.model_name = model_name
        self.device = device
        self.max_chunk_chars = max_chunk_chars
        self.chunk_overlap = chunk_overlap
        self._model = None

    def _ensure_embedding_model(self):
        if self._model is not None:
            return
        try:
            import torch
            from sentence_transformers import SentenceTransformer
        except ImportError as exc:
            raise RuntimeError(
                "EmbeddingGemma 2 mobile export requires PyTorch 2.4+, Transformers 5.19+, "
                "and Sentence Transformers 6.1+; macOS Intel must use a supported build host."
            ) from exc

        if not self.device:
            self.device = "cuda" if torch.cuda.is_available() else ("mps" if torch.backends.mps.is_available() else "cpu")

        logger.info("Loading embedding model %s on %s...", self.model_name, self.device)
        self._model = SentenceTransformer(
            self.model_name,
            device=self.device,
            config_kwargs={"vision_config": None, "audio_config": None},
        )
        self._model.max_seq_length = 512

    def embed_texts(self, texts: List[str], batch_size: int = 32) -> List[List[float]]:
        """Generates normalized EmbeddingGemma 2 document embeddings."""
        self._ensure_embedding_model()
        embeddings = self._model.encode(
            texts,
            batch_size=batch_size,
            normalize_embeddings=True,
            convert_to_numpy=True,
            show_progress_bar=False,
        )
        return embeddings.tolist()

    def chunk_document(self, doc: Document) -> List[Chunk]:
        """Heading-aware chunking preserving hierarchy and metadata."""
        lines = doc.content.splitlines()
        chunks = []
        current_heading = doc.title
        current_paras = []
        current_len = 0
        chunk_idx = 0

        for line in lines:
            line_str = line.strip()
            if line_str.startswith("#"):
                # Flush previous chunk if non-empty
                if current_paras:
                    text_block = "\n\n".join(current_paras).strip()
                    if len(text_block) > 20:
                        chunks.append(
                            Chunk(
                                id=f"{doc.id}_c{chunk_idx}",
                                doc_id=doc.id,
                                chunk_index=chunk_idx,
                                title=doc.title,
                                source=doc.source,
                                heading=current_heading,
                                content=text_block,
                                doc_type=doc.doc_type,
                                category=doc.metadata.get("category", "general"),
                            )
                        )
                        chunk_idx += 1
                    current_paras = []
                    current_len = 0
                current_heading = line_str.lstrip("#").strip()
            elif line_str:
                current_paras.append(line_str)
                current_len += len(line_str)
                if current_len >= self.max_chunk_chars:
                    text_block = "\n\n".join(current_paras).strip()
                    if len(text_block) > 20:
                        chunks.append(
                            Chunk(
                                id=f"{doc.id}_c{chunk_idx}",
                                doc_id=doc.id,
                                chunk_index=chunk_idx,
                                title=doc.title,
                                source=doc.source,
                                heading=current_heading,
                                content=text_block,
                                doc_type=doc.doc_type,
                                category=doc.metadata.get("category", "general"),
                            )
                        )
                        chunk_idx += 1
                    # retain slight overlap
                    current_paras = [current_paras[-1]] if len(current_paras) > 1 else []
                    current_len = sum(len(p) for p in current_paras)

        if current_paras:
            text_block = "\n\n".join(current_paras).strip()
            if len(text_block) > 20:
                chunks.append(
                    Chunk(
                        id=f"{doc.id}_c{chunk_idx}",
                        doc_id=doc.id,
                        chunk_index=chunk_idx,
                        title=doc.title,
                        source=doc.source,
                        heading=current_heading,
                        content=text_block,
                        doc_type=doc.doc_type,
                        category=doc.metadata.get("category", "general"),
                    )
                )

        return chunks

    def build_zvec_collection(
        self,
        chunks: List[Chunk],
        out_collection_path: Path,
        embeddings: Optional[List[List[float]]] = None,
    ) -> Path:
        """Builds native Zvec collection directory with HNSW vector + BM25 FTS index."""
        try:
            import zvec
        except ImportError as exc:
            raise RuntimeError(
                "Building the mobile bundle requires the Python zvec package; install data-pipeline requirements."
            ) from exc

        if embeddings is None:
            texts = [format_embedding_document(c.title, c.heading, c.content) for c in chunks]
            embeddings = self.embed_texts(texts)

        if len(embeddings) != len(chunks) or any(
            len(embedding) != EMBEDDING_DIMS for embedding in embeddings
        ):
            raise ValueError(f"Expected {len(chunks)} embeddings with {EMBEDDING_DIMS} dimensions")

        out_collection_path.parent.mkdir(parents=True, exist_ok=True)

        # Define Schema matching Flutter ZvecRagKnowledgeService expectations:
        # - A 768-dimensional FP32 embedding with an HNSW index
        # - Full-text indexing on content
        # - Scalar fields: title, source, heading, category, doc_id
        schema = zvec.CollectionSchema(
            name="knowledge_corpus",
            vectors=[
                zvec.VectorSchema(
                    "embedding",
                    data_type=zvec.DataType.VECTOR_FP32,
                    dimension=EMBEDDING_DIMS,
                    index_param=zvec.HnswIndexParam(),
                )
            ],
            fields=[
                zvec.FieldSchema(
                    "content",
                    zvec.DataType.STRING,
                    index_param=zvec.FtsIndexParam(),
                ),
                zvec.FieldSchema("title", zvec.DataType.STRING),
                zvec.FieldSchema("source", zvec.DataType.STRING),
                zvec.FieldSchema("heading", zvec.DataType.STRING),
                zvec.FieldSchema("category", zvec.DataType.STRING),
                zvec.FieldSchema("doc_id", zvec.DataType.STRING),
            ],
        )

        collection = zvec.create_and_open(str(out_collection_path), schema)
        try:
            for idx, (chunk, emb) in enumerate(zip(chunks, embeddings)):
                doc = zvec.Doc(
                    id=str(idx + 1),
                    vectors={"embedding": emb},
                    fields={
                        "content": chunk.content,
                        "title": chunk.title,
                        "source": chunk.source,
                        "heading": chunk.heading,
                        "category": chunk.category or "general",
                        "doc_id": chunk.doc_id,
                    },
                )
                collection.insert(doc)

            collection.optimize()
        finally:
            collection.close()

        assert_portable_index_alignment(out_collection_path)
        logger.info("Successfully built Zvec collection at %s with %d chunks", out_collection_path, len(chunks))
        return out_collection_path

