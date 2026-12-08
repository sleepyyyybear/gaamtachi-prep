"""Create advisor identity and session tables."""

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import mysql

revision = "0001_identity"
down_revision = None
branch_labels = None
depends_on = None


def upgrade():
    table_options = {
        "mysql_engine": "InnoDB",
        "mysql_charset": "utf8mb4",
        "mysql_collate": "utf8mb4_unicode_ci",
    }
    op.create_table(
        "advisor_accounts",
        sa.Column("subject_hash", mysql.VARBINARY(64), nullable=False),
        sa.Column("consent_at", mysql.DATETIME(fsp=6), nullable=True),
        sa.Column(
            "created_at",
            mysql.DATETIME(fsp=6),
            server_default=sa.text("CURRENT_TIMESTAMP(6)"),
            nullable=False,
        ),
        sa.PrimaryKeyConstraint("subject_hash"),
        **table_options,
    )
    op.create_table(
        "advisor_usage",
        sa.Column("subject_hash", mysql.VARBINARY(64), nullable=False),
        sa.Column("month", sa.Date(), nullable=False),
        sa.Column("question_count", sa.Integer(), server_default="0", nullable=False),
        sa.ForeignKeyConstraint(
            ["subject_hash"],
            ["advisor_accounts.subject_hash"],
            name="advisor_usage_account_fk",
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("subject_hash", "month"),
        **table_options,
    )
    op.create_table(
        "sessions",
        sa.Column("token_hash", mysql.VARBINARY(64), nullable=False),
        sa.Column("subject_hash", mysql.VARBINARY(64), nullable=False),
        sa.Column("provider", sa.String(length=16), nullable=False),
        sa.Column("expires_at", mysql.DATETIME(fsp=6), nullable=False),
        sa.Column("revoked_at", mysql.DATETIME(fsp=6), nullable=True),
        sa.Column(
            "created_at",
            mysql.DATETIME(fsp=6),
            server_default=sa.text("CURRENT_TIMESTAMP(6)"),
            nullable=False,
        ),
        sa.CheckConstraint("provider IN ('google','apple')", name="sessions_provider_chk"),
        sa.PrimaryKeyConstraint("token_hash"),
        **table_options,
    )
    op.create_index("sessions_subject_idx", "sessions", ["subject_hash"])
    op.create_index("sessions_expires_idx", "sessions", ["expires_at"])


def downgrade():
    op.drop_index("sessions_expires_idx", table_name="sessions")
    op.drop_index("sessions_subject_idx", table_name="sessions")
    op.drop_table("sessions")
    op.drop_table("advisor_usage")
    op.drop_table("advisor_accounts")