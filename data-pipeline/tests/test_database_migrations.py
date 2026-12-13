import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch

from alembic.config import Config
from alembic.script import ScriptDirectory
import sqlalchemy as sa
from sqlalchemy.dialects import mysql

from pipeline.database import migrations


class FakeResult:
    def __init__(self, row=None):
        self.row = row

    def first(self):
        return self.row


class FakeInspector:
    def __init__(self, tables=None, goose_version=(3, 1)):
        self.tables = set(tables or ())
        self.goose_version = goose_version

    def get_table_names(self):
        return sorted(self.tables)

    def get_columns(self, table_name):
        if table_name == migrations.GOOSE_TABLE:
            return [{"name": name} for name in ("id", "version_id", "is_applied")]
        result = []
        for name, spec in migrations.SCHEMA[table_name].columns.items():
            sql_type = getattr(mysql, spec.type_name)
            kwargs = {}
            if spec.length is not None:
                kwargs["length"] = spec.length
            if spec.fsp is not None:
                kwargs["fsp"] = spec.fsp
            if spec.collation:
                kwargs["collation"] = spec.collation
            if spec.unsigned:
                kwargs["unsigned"] = True
            result.append(
                {
                    "name": name,
                    "type": sql_type(**kwargs),
                    "nullable": spec.nullable,
                    "default": spec.default,
                }
            )
        return result

    def get_pk_constraint(self, table_name):
        return {"constrained_columns": list(migrations.SCHEMA[table_name].primary_key)}

    def get_unique_constraints(self, table_name):
        return [
            {"name": name, "column_names": list(columns)}
            for name, columns in migrations.SCHEMA[table_name].unique_constraints
        ]

    def get_indexes(self, table_name):
        return [
            {"name": name, "column_names": list(columns), "unique": False}
            for name, columns in migrations.SCHEMA[table_name].indexes
        ]

    def get_foreign_keys(self, table_name):
        return [
            {
                "name": name,
                "constrained_columns": list(columns),
                "referred_table": referred_table,
                "referred_columns": list(referred_columns),
                "options": {"ondelete": ondelete},
            }
            for name, columns, referred_table, referred_columns, ondelete
            in migrations.SCHEMA[table_name].foreign_keys
        ]

    def get_check_constraints(self, table_name):
        return [
            {"name": name, "sqltext": expression}
            for name, expression in migrations.SCHEMA[table_name].checks
        ]


class FakeConnection:
    def __init__(self, tables=None, goose_version=(3, 1)):
        self.inspector = FakeInspector(tables, goose_version)

    def execute(self, statement, parameters=None):
        if "information_schema.TABLES" in str(statement):
            return FakeResult(("InnoDB", "utf8mb4_unicode_ci"))
        if migrations.GOOSE_TABLE in str(statement):
            return FakeResult(self.inspector.goose_version)
        raise AssertionError(f"Unexpected SQL: {statement}")


class TestDatabaseMigrations(unittest.TestCase):
    def setUp(self):
        self.connection = FakeConnection()
        self.inspect_patcher = patch.object(
            migrations, "inspect", side_effect=lambda connection: connection.inspector
        )
        self.inspect_patcher.start()
        self.addCleanup(self.inspect_patcher.stop)

    def test_revision_history_matches_goose_order(self):
        config = Config(str(Path(migrations.CONFIG_PATH)))
        scripts = ScriptDirectory.from_config(config)
        revisions = {revision.revision: revision.down_revision for revision in scripts.walk_revisions()}

        self.assertEqual(
            revisions,
            {
                "0004_backup_events": "0003_doc_type",
                "0003_doc_type": "0002_corpus",
                "0002_corpus": "0001_identity",
                "0001_identity": None,
            },
        )

    def test_fresh_database_runs_alembic_upgrade(self):
        with patch.object(migrations.command, "upgrade") as upgrade, patch.object(
            migrations.command, "stamp"
        ) as stamp:
            result = migrations.upgrade_schema(self.connection)

        self.assertEqual(result, "upgraded")
        self.assertEqual(upgrade.call_args.args[1], "head")
        stamp.assert_not_called()

    def test_valid_goose_v3_schema_is_stamped_without_replaying_ddl(self):
        self.connection = FakeConnection(set(migrations.GOOSE_V3_SCHEMA) | {migrations.GOOSE_TABLE})
        with patch.object(migrations.command, "upgrade") as upgrade, patch.object(
            migrations.command, "stamp"
        ) as stamp:
            result = migrations.upgrade_schema(self.connection)

        self.assertEqual(result, "adopted")
        upgrade.assert_not_called()
        self.assertEqual(stamp.call_args.args[1], "0003_doc_type")

    def test_backup_schema_has_idempotency_and_pagination_keys(self):
        state = migrations.SCHEMA["advisor_backup_state"]
        events = migrations.SCHEMA["advisor_backup_events"]

        self.assertEqual(state.primary_key, ("subject_hash",))
        self.assertTrue(state.columns["last_cursor"].unsigned)
        self.assertEqual(events.primary_key, ("subject_hash", "event_id"))
        self.assertTrue(events.columns["cursor"].unsigned)
        self.assertEqual(
            events.unique_constraints,
            (("advisor_backup_events_subject_cursor_uq", ("subject_hash", "cursor")),),
        )
        self.assertEqual(
            events.indexes,
            (("advisor_backup_events_page_idx", ("subject_hash", "cursor")),),
        )

    def test_backup_revision_upgrade_and_downgrade_define_storage_contract(self):
        path = Path(__file__).parents[1] / "migrations" / "versions" / "0004_backup_events.py"
        spec = importlib.util.spec_from_file_location("backup_events_migration", path)
        revision = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(revision)

        with patch.object(revision.op, "create_table") as create_table, patch.object(
            revision.op, "create_index"
        ) as create_index:
            revision.upgrade()

        tables = {call.args[0]: call for call in create_table.call_args_list}
        self.assertEqual(set(tables), {"advisor_backup_state", "advisor_backup_events"})
        metadata = sa.MetaData()
        state_table = sa.Table("advisor_backup_state", metadata, *tables["advisor_backup_state"].args[1:])
        event_table = sa.Table("advisor_backup_events", metadata, *tables["advisor_backup_events"].args[1:])
        state_columns = state_table.columns
        event_columns = event_table.columns
        self.assertEqual(set(state_columns.keys()), {"subject_hash", "last_cursor"})
        self.assertEqual(tuple(column.name for column in state_table.primary_key.columns), ("subject_hash",))
        self.assertTrue(state_columns["last_cursor"].type.unsigned)
        self.assertEqual(
            set(event_columns.keys()), {"subject_hash", "event_id", "cursor", "event_payload", "created_at"}
        )
        self.assertEqual(
            tuple(column.name for column in event_table.primary_key.columns), ("subject_hash", "event_id")
        )
        self.assertTrue(event_columns["cursor"].type.unsigned)
        self.assertIsInstance(event_columns["event_payload"].type, mysql.JSON)
        unique = next(
            item
            for item in event_table.constraints
            if getattr(item, "name", None) == "advisor_backup_events_subject_cursor_uq"
        )
        self.assertEqual(tuple(column.name for column in unique.columns), ("subject_hash", "cursor"))
        create_index.assert_called_once_with(
            "advisor_backup_events_page_idx",
            "advisor_backup_events",
            ["subject_hash", "cursor"],
        )

        with patch.object(revision.op, "drop_index") as drop_index, patch.object(
            revision.op, "drop_table"
        ) as drop_table:
            revision.downgrade()
        drop_index.assert_called_once_with(
            "advisor_backup_events_page_idx", table_name="advisor_backup_events"
        )
        self.assertEqual(
            [call.args[0] for call in drop_table.call_args_list],
            ["advisor_backup_events", "advisor_backup_state"],
        )

    def test_goose_version_mismatch_is_rejected_before_stamp(self):
        self.connection = FakeConnection(
            set(migrations.SCHEMA) | {migrations.GOOSE_TABLE}, goose_version=(2, 1)
        )
        with patch.object(migrations.command, "stamp") as stamp:
            with self.assertRaisesRegex(migrations.MigrationStateError, "version 3"):
                migrations.upgrade_schema(self.connection)
        stamp.assert_not_called()

    def test_partial_goose_schema_is_rejected_before_stamp(self):
        tables = set(migrations.SCHEMA) - {"corpus_chunks"}
        self.connection = FakeConnection(tables | {migrations.GOOSE_TABLE})
        with patch.object(migrations.command, "stamp") as stamp:
            with self.assertRaisesRegex(migrations.MigrationStateError, "missing tables"):
                migrations.upgrade_schema(self.connection)
        stamp.assert_not_called()

    def test_schema_drift_is_rejected_before_stamp(self):
        self.connection = FakeConnection(set(migrations.SCHEMA) | {migrations.GOOSE_TABLE})
        original_get_columns = self.connection.inspector.get_columns

        def altered_columns(table_name):
            columns = original_get_columns(table_name)
            if table_name == "corpus_documents":
                for column in columns:
                    if column["name"] == "doc_type":
                        column["type"] = mysql.VARCHAR(length=31)
            return columns

        self.connection.inspector.get_columns = altered_columns
        with patch.object(migrations.command, "stamp") as stamp:
            with self.assertRaisesRegex(migrations.MigrationStateError, "SQL type"):
                migrations.upgrade_schema(self.connection)
        stamp.assert_not_called()

    def test_untracked_partial_application_schema_is_rejected(self):
        self.connection = FakeConnection({"advisor_accounts"})
        with patch.object(migrations.command, "upgrade") as upgrade:
            with self.assertRaisesRegex(migrations.MigrationStateError, "without Alembic or Goose"):
                migrations.upgrade_schema(self.connection)
        upgrade.assert_not_called()


if __name__ == "__main__":
    unittest.main()