from __future__ import annotations

import hashlib
import json
import logging
import os
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

from ..models import Chunk, DocType, Document

logger = logging.getLogger(__name__)

DEFAULT_E5_MODEL = "intfloat/multilingual-e5-small"


class MobileZvecDistributor:
    """Precomputes offline RAG knowledge base for mobile Flutter app into Zvec.

    Produces knowledge_corpus.zvec with:
    - 384-dimensional dense E5 vector embeddings (HNSW indexed)
    - Full-text BM25 index on content
    - Scalar metadata fields (title, source, heading, category, doc_id)
    """

    def __init__(
        self,
        model_name: str = DEFAULT_E5_MODEL,
        device: Optional[str] = None,
        max_chunk_chars: int = 1500,
        chunk_overlap: int = 150,
    ):
        self.model_name = model_name
        self.device = device
        self.max_chunk_chars = max_chunk_chars
        self.chunk_overlap = chunk_overlap
        self._tokenizer = None
        self._model = None

    def _ensure_embedding_model(self):
        if self._model is not None:
            return
        import torch
        from transformers import AutoModel, AutoTokenizer

        if not self.device:
            self.device = "cuda" if torch.cuda.is_available() else ("mps" if torch.backends.mps.is_available() else "cpu")

        logger.info("Loading embedding model %s on %s...", self.model_name, self.device)
        self._tokenizer = AutoTokenizer.from_pretrained(self.model_name)
        self._model = AutoModel.from_pretrained(self.model_name).to(self.device)
        self._model.eval()

    def embed_texts(self, texts: List[str], batch_size: int = 32) -> List[List[float]]:
        """Generates normalized 384-dim E5 embeddings with 'passage: ' prefix."""
        import torch

        self._ensure_embedding_model()
        all_embeddings = []

        # E5 requires 'passage: ' prefix for corpus documents
        prefixed_texts = [f"passage: {t.strip()}" for t in texts]

        for i in range(0, len(prefixed_texts), batch_size):
            batch = prefixed_texts[i : i + batch_size]
            encoded = self._tokenizer(
                batch,
                padding=True,
                truncation=True,
                max_length=512,
                return_tensors="pt",
            ).to(self.device)

            with torch.no_grad():
                outputs = self._model(**encoded)
                # Mean pooling
                mask = encoded["attention_mask"].unsqueeze(-1).expand(outputs.last_hidden_state.size()).float()
                sum_embeddings = torch.sum(outputs.last_hidden_state * mask, dim=1)
                sum_mask = torch.clamp(mask.sum(dim=1), min=1e-9)
                mean_pooled = sum_embeddings / sum_mask
                # Normalize L2
                normalized = torch.nn.functional.normalize(mean_pooled, p=2, dim=1)
                all_embeddings.extend(normalized.cpu().tolist())

        return all_embeddings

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
        source_dir: Optional[Path] = None,
    ) -> Path:
        """Builds native Zvec collection directory with HNSW vector + BM25 FTS index."""
        try:
            import zvec
        except ImportError:
            logger.info("zvec python package not found in current environment; falling back to native Dart Zvec seeder.")
            return self._build_via_dart_runner(source_dir or Path("data/curated"), out_collection_path)

        if embeddings is None:
            texts = [f"{c.heading}\n{c.content}" for c in chunks]
            embeddings = self.embed_texts(texts)

        out_collection_path.parent.mkdir(parents=True, exist_ok=True)

        # Define Schema matching Flutter ZvecRagKnowledgeService expectations:
        # - VectorSchema('embedding', 384, indexParams: HnswIndexParams())
        # - FieldSchema('content', DataType.string, indexParams: FtsIndexParams())
        # - Scalar fields: title, source, heading, category, doc_id
        schema = zvec.CollectionSchema(
            vectors=[
                zvec.VectorSchema("embedding", 384, index_params=zvec.HnswIndexParams())
            ],
            fields=[
                zvec.FieldSchema("content", zvec.DataType.STRING, index_params=zvec.FtsIndexParams()),
                zvec.FieldSchema("title", zvec.DataType.STRING),
                zvec.FieldSchema("source", zvec.DataType.STRING),
                zvec.FieldSchema("heading", zvec.DataType.STRING),
                zvec.FieldSchema("category", zvec.DataType.STRING),
                zvec.FieldSchema("doc_id", zvec.DataType.STRING),
            ],
        )

        collection = zvec.Collection.create(str(out_collection_path), schema)
        try:
            for idx, (chunk, emb) in enumerate(zip(chunks, embeddings)):
                doc = zvec.Doc(
                    pk=str(idx + 1),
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

        logger.info("Successfully built Zvec collection at %s with %d chunks", out_collection_path, len(chunks))
        return out_collection_path

    def _build_via_dart_runner(self, input_dir: Path, out_collection_path: Path) -> Path:
        """Invokes native Dart Zvec seeder tool (flutter/tool/seed_zvec_corpus.dart)."""
        import shutil
        import subprocess

        workspace_root = Path(__file__).resolve().parents[3]
        dart_tool = workspace_root / "flutter" / "tool" / "seed_zvec_corpus.dart"
        if not dart_tool.exists():
            raise FileNotFoundError(f"Dart seed tool not found at {dart_tool}")

        dart_bin = shutil.which("dart") or "/Users/leo/flutter/bin/dart"
        env = dict(os.environ)

        if "ZVEC_LIBRARY_PATH" not in env:
            home = Path.home()
            pub_cache_candidates = (
                list(home.glob(".pub-cache/hosted/pub.dev/zvec-*/build/zvec-sdk/osx-amd64/lib/libzvec_c_api.dylib"))
                + list(home.glob(".pub-cache/hosted/pub.dev/zvec-*/build/zvec-sdk/osx-arm64/lib/libzvec_c_api.dylib"))
            )
            if pub_cache_candidates:
                env["ZVEC_LIBRARY_PATH"] = str(pub_cache_candidates[0])

        cmd = [
            dart_bin,
            "run",
            str(dart_tool),
            "--input",
            str(input_dir.resolve()),
            "--out",
            str(out_collection_path.resolve()),
        ]
        logger.info("Executing native Dart Zvec runner: %s", " ".join(cmd))
        res = subprocess.run(cmd, cwd=str(workspace_root / "flutter"), env=env, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(f"Native Dart Zvec seeder failed with exit code {res.returncode}:\n{res.stderr}\n{res.stdout}")
        logger.info("Native Dart Zvec seeder succeeded:\n%s", res.stdout)
        return out_collection_path

