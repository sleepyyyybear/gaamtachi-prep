"""Add corpus document type and license metadata."""

from alembic import op
import sqlalchemy as sa

revision = "0003_doc_type"
down_revision = "0002_corpus"
branch_labels = None
depends_on = None


def upgrade():
    op.add_column(
        "corpus_documents",
        sa.Column("doc_type", sa.String(length=32), server_default="guideline", nullable=False),
    )
    op.add_column(
        "corpus_documents",
        sa.Column("license", sa.String(length=255), server_default="", nullable=False),
    )
    op.create_check_constraint(
        "corpus_documents_doc_type_chk",
        "corpus_documents",
        "doc_type IN ('guideline', 'book', 'education', 'research')",
    )


def downgrade():
    op.drop_constraint("corpus_documents_doc_type_chk", "corpus_documents", type_="check")
    op.drop_column("corpus_documents", "license")
    op.drop_column("corpus_documents", "doc_type")