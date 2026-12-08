import os
import sys
from contextlib import contextmanager
from types import ModuleType
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from sqlalchemy import create_engine, select

from pipeline.backend_sync import run_backend_sync, should_seed, sync_corpus
from pipeline.corpus_compat import CorpusPiece, parse_document
from pipeline.database.corpus_store import (
    CorpusRepository,
    corpus_chunks,
    corpus_documents,
    metadata,
)
from pipeline.embeddings import EmbeddingSettings, PassageEmbedder
from pipeline.cli import build_parser


class FakeEmbedder:
    dimension = 2

    def __init__(self, failure=False):
        self.failure = failure
        self.requests = []

    def embed_passages(self, texts):
        self.requests.append(texts)
        if self.failure:
            raise RuntimeError("embedding failed")
        return [[0.1, 0.2] for _ in texts]


class FakeCatalog:
    def __init__(self, checksum=None, events=None):
        self.stored_checksum = checksum
        self.events = events if events is not None else []
        self.saved = []

    def checksum(self, _document_id):
        return self.stored_checksum

    def save_document(self, document, pieces):
        self.events.append("save")
        self.stored_checksum = document.checksum
        self.saved.append((document, pieces))


class FakeIndex:
    def __init__(self, events=None, fail_upsert=False):
        self.events = events if events is not None else []
        self.fail_upsert = fail_upsert
        self.deleted = []
        self.upserts = []

    def delete_document(self, document_id):
        self.events.append("delete")
        self.deleted.append(document_id)

    def upsert_document(self, document, chunks):
        self.events.append("upsert")
        if self.fail_upsert:
            raise RuntimeError("index unavailable")
        self.upserts.append((document, chunks))


class FakeEngine:
    def __init__(self):
        self.disposed = False

    @contextmanager
    def begin(self):
        yield object()

    def dispose(self):
        self.disposed = True


class FakeLifecycleIndex:
    def __init__(self):
        self.ensured = False
        self.closed = False

    def ensure(self):
        self.ensured = True

    def close(self):
        self.closed = True


class TestBackendSync(unittest.TestCase):
    def setUp(self):
        self.document = parse_document(
            "---\ntitle: PrEP guide\nversion: 1\nlanguage: en\n---\nOne paragraph.\n\nAnother paragraph."
        )

    def test_production_seed_gate_matches_go_behavior(self):
        self.assertFalse(should_seed("production", None))
        self.assertFalse(should_seed("production", " no "))
        self.assertTrue(should_seed("production", "YES"))
        self.assertTrue(should_seed("development", None))

    def test_collection_is_ensured_even_when_production_seeding_is_disabled(self):
        from pipeline.qdrant_index import QdrantIndex

        admin_engine = FakeEngine()
        app_engine = FakeEngine()
        index = FakeLifecycleIndex()
        app_url = SimpleNamespace(database="advisor", username="app", password="secret")
        admin_url = SimpleNamespace(database=None, username="root", password="secret")
        with (
            patch.dict(
                os.environ,
                {
                    "DATABASE_URL": "app-dsn",
                    "DATABASE_ADMIN_URL": "admin-dsn",
                    "APP_ENV": "production",
                    "SEED_CONTENT": "false",
                    "EMBED_DIM": "3",
                },
                clear=True,
            ),
            patch("pipeline.backend_sync.mysql_url_from_dsn", side_effect=[app_url, admin_url]),
            patch("pipeline.backend_sync.create_mysql_engine", side_effect=[admin_engine, app_engine]),
            patch("pipeline.backend_sync.provision_database"),
            patch("pipeline.backend_sync.upgrade_schema", return_value="upgraded"),
            patch.object(QdrantIndex, "from_environment", return_value=index),
            patch("pipeline.backend_sync.load_corpus_directory") as load_corpus,
        ):
            result = run_backend_sync(Path("unused"))

        self.assertTrue(result.seeding_skipped)
        self.assertEqual(result.schema_action, "upgraded")
        self.assertTrue(index.ensured)
        self.assertTrue(index.closed)
        self.assertTrue(admin_engine.disposed)
        self.assertTrue(app_engine.disposed)
        load_corpus.assert_not_called()

    def test_unchanged_checksum_skips_embedding_and_writes(self):
        catalog = FakeCatalog(self.document.checksum)
        embedder = FakeEmbedder()
        index = FakeIndex()

        loaded = sync_corpus([self.document], catalog, embedder, index)

        self.assertEqual(loaded, 0)
        self.assertEqual(embedder.requests, [])
        self.assertEqual(index.deleted, [])
        self.assertEqual(catalog.saved, [])

    def test_changed_document_replaces_index_before_saving_checksum(self):
        events = []
        catalog = FakeCatalog("old-checksum", events)
        index = FakeIndex(events)
        embedder = FakeEmbedder()

        loaded = sync_corpus([self.document], catalog, embedder, index)

        self.assertEqual(loaded, 1)
        self.assertEqual(events, ["delete", "upsert", "save"])
        self.assertEqual(embedder.requests[0], [
            f"{self.document.title}\nOne paragraph. Another paragraph."
        ])
        self.assertEqual(index.upserts[0][1][0].document_id, self.document.id)
        self.assertEqual(catalog.stored_checksum, self.document.checksum)

    def test_index_failure_keeps_old_checksum_for_retry(self):
        catalog = FakeCatalog("old-checksum")
        index = FakeIndex(fail_upsert=True)
        embedder = FakeEmbedder()

        with self.assertRaisesRegex(RuntimeError, "index unavailable"):
            sync_corpus([self.document], catalog, embedder, index)
        self.assertEqual(catalog.stored_checksum, "old-checksum")

        index.fail_upsert = False
        self.assertEqual(sync_corpus([self.document], catalog, embedder, index), 1)
        self.assertEqual(catalog.stored_checksum, self.document.checksum)

    def test_sqlalchemy_repository_replaces_rows_transactionally(self):
        engine = create_engine("sqlite+pysqlite:///:memory:")
        metadata.create_all(engine)
        self.addCleanup(engine.dispose)
        repository = CorpusRepository(engine)
        pieces = [CorpusPiece("chunk-1", 0, "first"), CorpusPiece("chunk-2", 1, "second")]

        repository.save_document(self.document, pieces)
        self.assertEqual(repository.checksum(self.document.id), self.document.checksum)
        updated = parse_document(
            "---\ntitle: PrEP guide\nversion: 1\nlanguage: en\n---\nUpdated content."
        )
        repository.save_document(updated, [CorpusPiece("chunk-new", 0, "updated")])

        with engine.connect() as connection:
            documents = connection.execute(select(corpus_documents)).mappings().all()
            chunks = connection.execute(select(corpus_chunks)).mappings().all()
        self.assertEqual(len(documents), 1)
        self.assertEqual(documents[0]["checksum"], updated.checksum)
        self.assertEqual([chunk["id"] for chunk in chunks], ["chunk-new"])

    def test_openai_embedding_options_and_dimension_validation(self):
        class FakeEmbeddings:
            def __init__(self):
                self.options = None

            def create(self, **options):
                self.options = options
                return SimpleNamespace(
                    data=[
                        SimpleNamespace(index=1, embedding=[0.3, 0.4]),
                        SimpleNamespace(index=0, embedding=[0.1, 0.2]),
                    ]
                )

        class FakeOpenAIClient:
            def __init__(self):
                self.embeddings = FakeEmbeddings()

        client = FakeOpenAIClient()
        settings = EmbeddingSettings(
            provider="openai",
            model="embed/text-embedding-test",
            dimension=2,
            send_dimensions=True,
            input_type_mode="field",
            api_key="secret",
            base_url="https://example.test/v1",
        )

        vectors = PassageEmbedder(settings, client).embed_passages(["a", "b"])

        self.assertEqual(vectors, [[0.1, 0.2], [0.3, 0.4]])
        self.assertEqual(client.embeddings.options["model"], "text-embedding-test")
        self.assertEqual(client.embeddings.options["dimensions"], 2)
        self.assertEqual(
            client.embeddings.options["extra_body"],
            {"input_type": "passage", "truncate": "END"},
        )

    def test_google_embedding_options_are_forwarded(self):
        class FakeGoogleModels:
            def __init__(self):
                self.options = None

            def embed_content(self, **options):
                self.options = options
                return SimpleNamespace(
                    embeddings=[SimpleNamespace(values=[0.1, 0.2])]
                )

        client = SimpleNamespace(models=FakeGoogleModels())
        class FakeEmbedContentConfig:
            def __init__(self, **options):
                self.__dict__.update(options)

        google_package = ModuleType("google")
        google_package.__path__ = []
        genai_package = ModuleType("google.genai")
        genai_package.__path__ = []
        genai_package.types = SimpleNamespace(EmbedContentConfig=FakeEmbedContentConfig)
        settings = EmbeddingSettings(
            provider="googleai",
            model="googleai/gemini-embedding-test",
            dimension=2,
            send_dimensions=True,
            input_type_mode="none",
            api_key="secret",
            passage_task_type="RETRIEVAL_DOCUMENT",
        )

        with patch.dict(
            sys.modules,
            {
                "google": google_package,
                "google.genai": genai_package,
                "google.genai.types": genai_package.types,
            },
        ):
            vectors = PassageEmbedder(settings, client).embed_passages(["passage"])

        self.assertEqual(vectors, [[0.1, 0.2]])
        self.assertEqual(client.models.options["model"], "gemini-embedding-test")
        self.assertIsInstance(client.models.options["config"], FakeEmbedContentConfig)
        self.assertEqual(client.models.options["config"].task_type, "RETRIEVAL_DOCUMENT")
        self.assertEqual(client.models.options["config"].output_dimensionality, 2)

    def test_backend_sync_cli_command_wires_input_and_force_option(self):
        args = build_parser().parse_args(
            ["backend-sync", "--input-dir", "/tmp/curated", "--force-reembed"]
        )
        self.assertEqual(args.input_dir, "/tmp/curated")
        self.assertTrue(args.force_reembed)
        self.assertEqual(args.func.__name__, "cmd_backend_sync")


if __name__ == "__main__":
    unittest.main()