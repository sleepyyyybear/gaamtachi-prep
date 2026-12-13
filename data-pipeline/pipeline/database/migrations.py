"""Alembic upgrade and safe adoption of the former Goose-managed schema."""

from dataclasses import dataclass
from pathlib import Path
import re

from alembic import command
from alembic.config import Config
from sqlalchemy import inspect, text
from sqlalchemy.engine import Connection

ALEMBIC_HEAD = "head"
GOOSE_VERSION = 3
GOOSE_TABLE = "goose_db_version"
ALEMBIC_TABLE = "alembic_version"
CONFIG_PATH = Path(__file__).resolve().parents[2] / "alembic.ini"


class MigrationStateError(RuntimeError):
    """The existing database cannot be safely migrated or adopted."""


@dataclass(frozen=True)
class ColumnSpec:
    type_name: str
    nullable: bool = False
    length: int | None = None
    fsp: int | None = None
    default: str | None = None
    collation: str | None = None
    unsigned: bool = False


@dataclass(frozen=True)
class TableSpec:
    columns: dict[str, ColumnSpec]
    primary_key: tuple[str, ...]
    unique_constraints: tuple[tuple[str, tuple[str, ...]], ...] = ()
    indexes: tuple[tuple[str, tuple[str, ...]], ...] = ()
    foreign_keys: tuple[tuple[str, tuple[str, ...], str, tuple[str, ...], str], ...] = ()
    checks: tuple[tuple[str, str], ...] = ()


def _column(
    type_name,
    *,
    nullable=False,
    length=None,
    fsp=None,
    default=None,
    collation=None,
    unsigned=False,
):
    return ColumnSpec(type_name, nullable, length, fsp, default, collation, unsigned)


SCHEMA = {
    "advisor_accounts": TableSpec(
        columns={
            "subject_hash": _column("VARBINARY", length=64),
            "consent_at": _column("DATETIME", nullable=True, fsp=6),
            "created_at": _column("DATETIME", fsp=6, default="CURRENT_TIMESTAMP(6)"),
        },
        primary_key=("subject_hash",),
    ),
    "advisor_usage": TableSpec(
        columns={
            "subject_hash": _column("VARBINARY", length=64),
            "month": _column("DATE"),
            "question_count": _column("INTEGER", default="0"),
        },
        primary_key=("subject_hash", "month"),
        foreign_keys=(
            (
                "advisor_usage_account_fk",
                ("subject_hash",),
                "advisor_accounts",
                ("subject_hash",),
                "CASCADE",
            ),
        ),
    ),
    "sessions": TableSpec(
        columns={
            "token_hash": _column("VARBINARY", length=64),
            "subject_hash": _column("VARBINARY", length=64),
            "provider": _column("VARCHAR", length=16),
            "expires_at": _column("DATETIME", fsp=6),
            "revoked_at": _column("DATETIME", nullable=True, fsp=6),
            "created_at": _column("DATETIME", fsp=6, default="CURRENT_TIMESTAMP(6)"),
        },
        primary_key=("token_hash",),
        indexes=(
            ("sessions_subject_idx", ("subject_hash",)),
            ("sessions_expires_idx", ("expires_at",)),
        ),
        checks=(("sessions_provider_chk", "provider IN ('google','apple')"),),
    ),
    "corpus_documents": TableSpec(
        columns={
            "id": _column("CHAR", length=36),
            "title": _column("VARCHAR", length=255, collation="utf8mb4_bin"),
            "version": _column("VARCHAR", length=64, default="''"),
            "language": _column("VARCHAR", length=8),
            "source": _column("VARCHAR", length=1024, default="''"),
            "checksum": _column("VARCHAR", length=128),
            "updated_at": _column("DATETIME", fsp=6, default="CURRENT_TIMESTAMP(6)"),
            "doc_type": _column("VARCHAR", length=32, default="'guideline'"),
            "license": _column("VARCHAR", length=255, default="''"),
        },
        primary_key=("id",),
        unique_constraints=(
            ("corpus_documents_title_uq", ("title", "version", "language")),
        ),
        checks=(
            ("corpus_documents_language_chk", "language IN ('en','vi')"),
            (
                "corpus_documents_doc_type_chk",
                "doc_type IN ('guideline', 'book', 'education', 'research')",
            ),
        ),
    ),
    "corpus_chunks": TableSpec(
        columns={
            "id": _column("CHAR", length=36),
            "document_id": _column("CHAR", length=36),
            "idx": _column("INTEGER"),
            "content": _column("MEDIUMTEXT"),
        },
        primary_key=("id",),
        unique_constraints=(("corpus_chunks_doc_idx_uq", ("document_id", "idx")),),
        foreign_keys=(
            (
                "corpus_chunks_document_fk",
                ("document_id",),
                "corpus_documents",
                ("id",),
                "CASCADE",
            ),
        ),
    ),
    "advisor_backup_state": TableSpec(
        columns={
            "subject_hash": _column("VARBINARY", length=64),
            "last_cursor": _column("BIGINT", default="0", unsigned=True),
        },
        primary_key=("subject_hash",),
    ),
    "advisor_backup_events": TableSpec(
        columns={
            "subject_hash": _column("VARBINARY", length=64),
            "event_id": _column("VARBINARY", length=256),
            "cursor": _column("BIGINT", unsigned=True),
            "event_payload": _column("JSON"),
            "created_at": _column("DATETIME", fsp=6, default="CURRENT_TIMESTAMP(6)"),
        },
        primary_key=("subject_hash", "event_id"),
        unique_constraints=(
            ("advisor_backup_events_subject_cursor_uq", ("subject_hash", "cursor")),
        ),
        indexes=(
            ("advisor_backup_events_page_idx", ("subject_hash", "cursor")),
        ),
    ),
}

GOOSE_V3_SCHEMA = {
    name: table for name, table in SCHEMA.items()
    if name not in {"advisor_backup_state", "advisor_backup_events"}
}


def _normalize_default(value):
    if value is None:
        return None
    normalized = str(value).strip()
    if len(normalized) >= 2 and normalized[0] == normalized[-1] == "'":
        literal = normalized[1:-1].replace("''", "'")
        return f"literal:{literal}".lower()
    while normalized.startswith("(") and normalized.endswith(")"):
        normalized = normalized[1:-1].strip()
    return normalized.lower()


def _normalize_check(expression):
    normalized = str(expression).lower().replace("_utf8mb4", "")
    return re.sub(r"[^a-z0-9_]", "", normalized)


def _type_matches(actual, expected):
    if type(actual).__name__.upper() != expected.type_name:
        return False
    if expected.length is not None and getattr(actual, "length", None) != expected.length:
        return False
    if expected.fsp is not None and getattr(actual, "fsp", None) != expected.fsp:
        return False
    if bool(getattr(actual, "unsigned", False)) != expected.unsigned:
        return False
    return True


def validate_goose_schema(connection: Connection, inspector=None) -> None:
    """Reject schema drift before an existing Goose database is stamped."""
    inspector = inspector or inspect(connection)
    problems = []
    existing_tables = set(inspector.get_table_names())
    missing_tables = set(GOOSE_V3_SCHEMA) - existing_tables
    if missing_tables:
        problems.append(f"missing tables: {', '.join(sorted(missing_tables))}")

    for table_name, table_spec in GOOSE_V3_SCHEMA.items():
        if table_name not in existing_tables:
            continue
        actual_columns = {column["name"]: column for column in inspector.get_columns(table_name)}
        if set(actual_columns) != set(table_spec.columns):
            missing = set(table_spec.columns) - set(actual_columns)
            extra = set(actual_columns) - set(table_spec.columns)
            problems.append(
                f"{table_name} columns differ (missing={sorted(missing)}, extra={sorted(extra)})"
            )
        for name, expected in table_spec.columns.items():
            actual = actual_columns.get(name)
            if actual is None:
                continue
            if not _type_matches(actual["type"], expected):
                problems.append(f"{table_name}.{name} has an unexpected SQL type")
            if bool(actual.get("nullable")) != expected.nullable:
                problems.append(f"{table_name}.{name} nullability differs")
            if _normalize_default(actual.get("default")) != _normalize_default(expected.default):
                problems.append(f"{table_name}.{name} default differs")
            actual_collation = getattr(actual["type"], "collation", None)
            if expected.collation and actual_collation != expected.collation:
                problems.append(f"{table_name}.{name} collation differs")

        primary_key = tuple(inspector.get_pk_constraint(table_name).get("constrained_columns") or ())
        if primary_key != table_spec.primary_key:
            problems.append(f"{table_name} primary key differs")

        actual_unique = {
            (constraint.get("name"), tuple(constraint.get("column_names") or ()))
            for constraint in inspector.get_unique_constraints(table_name)
        }
        if actual_unique != set(table_spec.unique_constraints):
            problems.append(f"{table_name} unique constraints differ")

        actual_indexes = {
            (index.get("name"), tuple(index.get("column_names") or ()))
            for index in inspector.get_indexes(table_name)
            if not index.get("unique")
        }
        if actual_indexes != set(table_spec.indexes):
            problems.append(f"{table_name} indexes differ")

        actual_foreign_keys = {
            (
                foreign_key.get("name"),
                tuple(foreign_key.get("constrained_columns") or ()),
                foreign_key.get("referred_table"),
                tuple(foreign_key.get("referred_columns") or ()),
                (foreign_key.get("options") or {}).get("ondelete", "").upper(),
            )
            for foreign_key in inspector.get_foreign_keys(table_name)
        }
        if actual_foreign_keys != set(table_spec.foreign_keys):
            problems.append(f"{table_name} foreign keys differ")

        actual_checks = {
            (check.get("name"), _normalize_check(check.get("sqltext", "")))
            for check in inspector.get_check_constraints(table_name)
        }
        expected_checks = {
            (name, _normalize_check(expression)) for name, expression in table_spec.checks
        }
        if actual_checks != expected_checks:
            problems.append(f"{table_name} check constraints differ")

        table_status = connection.execute(
            text(
                "SELECT ENGINE, TABLE_COLLATION FROM information_schema.TABLES "
                "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = :table_name"
            ),
            {"table_name": table_name},
        ).first()
        if table_status is None or str(table_status[0]).upper() != "INNODB":
            problems.append(f"{table_name} is not an InnoDB table")
        elif table_status[1] != "utf8mb4_unicode_ci":
            problems.append(f"{table_name} table collation differs")

    if problems:
        raise MigrationStateError(
            "Goose v3 schema does not match the expected Go contract: " + "; ".join(problems)
        )


def _require_goose_v3(connection: Connection, inspector) -> None:
    columns = {column["name"] for column in inspector.get_columns(GOOSE_TABLE)}
    required_columns = {"id", "version_id", "is_applied"}
    if not required_columns <= columns:
        raise MigrationStateError("Goose migration table has an unsupported structure")
    row = connection.execute(
        text(
            f"SELECT version_id, is_applied FROM `{GOOSE_TABLE}` "
            "ORDER BY id DESC LIMIT 1"
        )
    ).first()
    if row is None:
        raise MigrationStateError("Goose migration table has no applied migration history")
    try:
        version_id, is_applied = int(row[0]), int(row[1])
    except (TypeError, ValueError, IndexError) as error:
        raise MigrationStateError("Goose migration history is invalid") from error
    if version_id != GOOSE_VERSION or is_applied != 1:
        raise MigrationStateError(
            f"Goose schema must be at applied version {GOOSE_VERSION} before adoption"
        )


def _alembic_config(connection: Connection) -> Config:
    config = Config(str(CONFIG_PATH))
    config.attributes["connection"] = connection
    return config


def upgrade_schema(connection: Connection) -> str:
    """Upgrade a fresh/Alembic database, or safely adopt a valid Goose v3 database.

    Returns ``"upgraded"`` or ``"adopted"`` to make the chosen path observable to callers.
    """
    inspector = inspect(connection)
    table_names = set(inspector.get_table_names())
    application_tables = table_names & set(SCHEMA)
    config = _alembic_config(connection)

    if ALEMBIC_TABLE in table_names:
        command.upgrade(config, ALEMBIC_HEAD)
        return "upgraded"

    if GOOSE_TABLE in table_names:
        _require_goose_v3(connection, inspector)
        validate_goose_schema(connection, inspector)
        command.stamp(config, "0003_doc_type")
        return "adopted"

    if application_tables:
        raise MigrationStateError(
            "Found application tables without Alembic or Goose history; refusing to guess their version"
        )

    command.upgrade(config, ALEMBIC_HEAD)
    return "upgraded"