"""Add subject-scoped immutable advisor backup events."""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import mysql

revision = "0004_backup_events"
down_revision = "0003_doc_type"
branch_labels = None
depends_on = None


def upgrade():
    table_options = {
        "mysql_engine": "InnoDB",
        "mysql_charset": "utf8mb4",
        "mysql_collate": "utf8mb4_unicode_ci",
    }
    op.create_table(
        "advisor_backup_state",
        sa.Column("subject_hash", mysql.VARBINARY(length=64), nullable=False),
        sa.Column("last_cursor", mysql.BIGINT(unsigned=True), server_default="0", nullable=False),
        sa.PrimaryKeyConstraint("subject_hash"),
        **table_options,
    )
    op.create_table(
        "advisor_backup_events",
        sa.Column("subject_hash", mysql.VARBINARY(length=64), nullable=False),
        sa.Column("event_id", mysql.VARBINARY(length=256), nullable=False),
        sa.Column("cursor", mysql.BIGINT(unsigned=True), nullable=False),
        sa.Column("event_payload", mysql.JSON(), nullable=False),
        sa.Column(
            "created_at",
            mysql.DATETIME(fsp=6),
            server_default=sa.text("CURRENT_TIMESTAMP(6)"),
            nullable=False,
        ),
        sa.PrimaryKeyConstraint("subject_hash", "event_id"),
        sa.UniqueConstraint(
            "subject_hash", "cursor", name="advisor_backup_events_subject_cursor_uq"
        ),
        **table_options,
    )
    op.create_index(
        "advisor_backup_events_page_idx",
        "advisor_backup_events",
        ["subject_hash", "cursor"],
    )


def downgrade():
    op.drop_index("advisor_backup_events_page_idx", table_name="advisor_backup_events")
    op.drop_table("advisor_backup_events")
    op.drop_table("advisor_backup_state")