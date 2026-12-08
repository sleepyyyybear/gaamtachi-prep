"""One-shot MySQL schema and curated-corpus synchronization workflow."""

from dataclasses import dataclass
import logging
import os
from pathlib import Path
from typing import Protocol

from .corpus_compat import CorpusDocument, CorpusPiece, IndexedChunk, chunk_document, load_corpus_directory
from .database.connections import create_mysql_engine, mysql_url_from_dsn, provision_database
from .database.corpus_store import CorpusRepository
from .database.migrations import upgrade_schema
from .embeddings import EmbeddingSettings, PassageEmbedder

logger = logging.getLogger(__name__)


class CorpusIndex(Protocol):
    def delete_document(self, document_id: str) -> None: ...

    def upsert_document(self, document: CorpusDocument, chunks: list[IndexedChunk]) -> None: ...


class PassageEmbedding(Protocol):
    dimension: int

    def embed_passages(self, texts: list[str]) -> list[list[float]]: ...


class CorpusCatalog(Protocol):
    def checksum(self, document_id: str) -> str | None: ...

    def save_document(self, document: CorpusDocument, pieces: list[CorpusPiece]) -> None: ...


def should_seed(app_env: str, setting: str | None) -> bool:
    normalized = (setting or "").strip().lower()
    if normalized in {"false", "0", "no"}:
        return False
    if normalized in {"true", "1", "yes"}:
        return True
    return app_env != "production"


def sync_corpus(
    documents: list[CorpusDocument],
    catalog: CorpusCatalog,
    embedder: PassageEmbedding,
    index: CorpusIndex | None = None,
    *,
    force_reembed: bool = False,
    batch_size: int = 16,
) -> int:
    if batch_size < 1:
        raise ValueError("embedding batch size must be positive")
    loaded = 0
    for document in documents:
        if catalog.checksum(document.id) == document.checksum and not force_reembed:
            logger.info("unchanged: %s", document.name)
            continue

        pieces = chunk_document(document)
        indexed_chunks = []
        for start in range(0, len(pieces), batch_size):
            batch = pieces[start : start + batch_size]
            passages = [f"{document.title}\n{piece.text}" for piece in batch]
            vectors = embedder.embed_passages(passages)
            if len(vectors) != len(batch):
                raise ValueError(
                    f"embedding provider returned {len(vectors)} vectors for {len(batch)} passages"
                )
            for piece, vector in zip(batch, vectors, strict=True):
                if len(vector) != embedder.dimension:
                    raise ValueError(
                        f"embedding has {len(vector)} dimensions, EMBED_DIM is {embedder.dimension}"
                    )
                indexed_chunks.append(
                    IndexedChunk(
                        id=piece.id,
                        document_id=document.id,
                        title=document.title,
                        version=document.version,
                        language=document.language,
                        doc_type=document.doc_type,
                        text=piece.text,
                        dense=vector,
                    )
                )

        if index is not None:
            index.delete_document(document.id)
            index.upsert_document(document, indexed_chunks)
        catalog.save_document(document, pieces)
        logger.info("loaded: %s (%d passages)", document.name, len(pieces))
        loaded += 1
    return loaded


@dataclass(frozen=True)
class SyncResult:
    schema_action: str
    documents_loaded: int
    documents_total: int
    seeding_skipped: bool


def run_backend_sync(
    corpus_dir: Path,
    *,
    force_reembed: bool = False,
    index: CorpusIndex | None = None,
) -> SyncResult:
    database_dsn = os.getenv("DATABASE_URL", "").strip()
    admin_dsn = os.getenv("DATABASE_ADMIN_URL", "").strip()
    if not database_dsn:
        raise ValueError("DATABASE_URL is required")
    if not admin_dsn:
        raise ValueError("DATABASE_ADMIN_URL is required")

    app_url = mysql_url_from_dsn(database_dsn)
    if not app_url.database:
        raise ValueError("DATABASE_URL must name the application database")
    admin_url = mysql_url_from_dsn(admin_dsn, database=None)
    user_host = os.getenv("DATABASE_USER_HOST", "%").strip() or "%"

    admin_engine = create_mysql_engine(admin_dsn, database=None)
    try:
        with admin_engine.begin() as connection:
            provision_database(connection, app_url, admin_url, user_host)
    finally:
        admin_engine.dispose()

    app_engine = create_mysql_engine(database_dsn)
    try:
        with app_engine.begin() as connection:
            schema_action = upgrade_schema(connection)
        logger.info("MySQL schema %s", schema_action)

        owns_index = index is None
        if owns_index:
            from .qdrant_index import QdrantIndex

            index = QdrantIndex.from_environment()
        try:
            if hasattr(index, "ensure"):
                index.ensure()

            app_env = os.getenv("APP_ENV", "production").strip() or "production"
            seed_setting = os.getenv("SEED_CONTENT")
            if not should_seed(app_env, seed_setting):
                logger.info("curated corpus sync skipped by APP_ENV/SEED_CONTENT policy")
                return SyncResult(schema_action, 0, 0, True)

            documents = load_corpus_directory(corpus_dir)
            settings = EmbeddingSettings.from_environment()
            embedder = PassageEmbedder(settings)
            try:
                loaded = sync_corpus(
                    documents,
                    CorpusRepository(app_engine),
                    embedder,
                    index,
                    force_reembed=force_reembed,
                )
            finally:
                embedder.close()
            logger.info("backend corpus sync complete: %d/%d documents loaded", loaded, len(documents))
            return SyncResult(schema_action, loaded, len(documents), False)
        finally:
            if owns_index:
                index.close()
    finally:
        app_engine.dispose()