"""Create curated corpus document and chunk tables."""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import mysql

revision = "0002_corpus"
down_revision = "0001_identity"
branch_labels = None
depends_on = None


def upgrade():
    table_options = {
        "mysql_engine": "InnoDB",
        "mysql_charset": "utf8mb4",
        "mysql_collate": "utf8mb4_unicode_ci",
    }
    op.create_table(
        "corpus_documents",
        sa.Column("id", mysql.CHAR(length=36), nullable=False),
        sa.Column(
            "title",
            mysql.VARCHAR(length=255, charset="utf8mb4", collation="utf8mb4_bin"),
            nullable=False,
        ),
        sa.Column("version", sa.String(length=64), server_default="", nullable=False),
        sa.Column("language", sa.String(length=8), nullable=False),
        sa.Column("source", sa.String(length=1024), server_default="", nullable=False),
        sa.Column("checksum", sa.String(length=128), nullable=False),
        sa.Column(
            "updated_at",
            mysql.DATETIME(fsp=6),
            server_default=sa.text("CURRENT_TIMESTAMP(6)"),
            nullable=False,
        ),
        sa.CheckConstraint("language IN ('en','vi')", name="corpus_documents_language_chk"),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint(
            "title", "version", "language", name="corpus_documents_title_uq"
        ),
        **table_options,
    )
    op.create_table(
        "corpus_chunks",
        sa.Column("id", mysql.CHAR(length=36), nullable=False),
        sa.Column("document_id", mysql.CHAR(length=36), nullable=False),
        sa.Column("idx", sa.Integer(), nullable=False),
        sa.Column("content", mysql.MEDIUMTEXT(), nullable=False),
        sa.ForeignKeyConstraint(
            ["document_id"],
            ["corpus_documents.id"],
            name="corpus_chunks_document_fk",
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("document_id", "idx", name="corpus_chunks_doc_idx_uq"),
        **table_options,
    )


def downgrade():
    op.drop_table("corpus_chunks")
    op.drop_table("corpus_documents")