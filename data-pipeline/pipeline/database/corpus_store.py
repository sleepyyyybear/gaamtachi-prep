"""SQLAlchemy persistence for the advisor's MySQL corpus tables."""

from datetime import datetime, timezone

from sqlalchemy import (
    CHAR,
    CheckConstraint,
    Column,
    DateTime,
    ForeignKey,
    Integer,
    MetaData,
    String,
    Table,
    Text,
    UniqueConstraint,
    delete,
    insert,
    select,
    update,
)

from ..corpus_compat import CorpusDocument, CorpusPiece

metadata = MetaData()
corpus_documents = Table(
    "corpus_documents",
    metadata,
    Column("id", CHAR(36), primary_key=True),
    Column("title", String(255), nullable=False),
    Column("version", String(64), nullable=False, server_default=""),
    Column("language", String(8), nullable=False),
    Column("source", String(1024), nullable=False, server_default=""),
    Column("checksum", String(128), nullable=False),
    Column("updated_at", DateTime(), nullable=False),
    Column("doc_type", String(32), nullable=False, server_default="guideline"),
    Column("license", String(255), nullable=False, server_default=""),
    UniqueConstraint("title", "version", "language", name="corpus_documents_title_uq"),
    CheckConstraint("language IN ('en','vi')", name="corpus_documents_language_chk"),
    CheckConstraint(
        "doc_type IN ('guideline','book','education','research')",
        name="corpus_documents_doc_type_chk",
    ),
)
corpus_chunks = Table(
    "corpus_chunks",
    metadata,
    Column("id", CHAR(36), primary_key=True),
    Column(
        "document_id",
        CHAR(36),
        ForeignKey("corpus_documents.id", name="corpus_chunks_document_fk", ondelete="CASCADE"),
        nullable=False,
    ),
    Column("idx", Integer(), nullable=False),
    Column("content", Text(), nullable=False),
    UniqueConstraint("document_id", "idx", name="corpus_chunks_doc_idx_uq"),
)


class CorpusRepository:
    def __init__(self, engine):
        self.engine = engine

    def checksum(self, document_id: str) -> str | None:
        with self.engine.connect() as connection:
            return connection.execute(
                select(corpus_documents.c.checksum).where(corpus_documents.c.id == document_id)
            ).scalar_one_or_none()

    def save_document(self, document: CorpusDocument, pieces: list[CorpusPiece]) -> None:
        updated_at = datetime.now(timezone.utc).replace(tzinfo=None)
        values = {
            "id": document.id,
            "title": document.title,
            "version": document.version,
            "language": document.language,
            "source": document.source,
            "checksum": document.checksum,
            "updated_at": updated_at,
            "doc_type": document.doc_type,
            "license": document.license,
        }
        with self.engine.begin() as connection:
            exists = connection.execute(
                select(corpus_documents.c.id).where(corpus_documents.c.id == document.id)
            ).first()
            if exists:
                connection.execute(
                    update(corpus_documents)
                    .where(corpus_documents.c.id == document.id)
                    .values(**{key: value for key, value in values.items() if key != "id"})
                )
            else:
                connection.execute(insert(corpus_documents).values(**values))

            connection.execute(delete(corpus_chunks).where(corpus_chunks.c.document_id == document.id))
            if pieces:
                connection.execute(
                    insert(corpus_chunks),
                    [
                        {
                            "id": piece.id,
                            "document_id": document.id,
                            "idx": piece.index,
                            "content": piece.text,
                        }
                        for piece in pieces
                    ],
                )