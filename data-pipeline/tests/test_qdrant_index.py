import unittest
from types import SimpleNamespace

from qdrant_client import models

from pipeline.corpus_compat import IndexedChunk, parse_document
from pipeline.qdrant_index import QdrantIndex, QdrantSettings


class FakeQdrantClient:
    def __init__(self, *, exists=False, dimension=3, distance=models.Distance.COSINE, modifier=models.Modifier.IDF):
        self.exists = exists
        self.dimension = dimension
        self.distance = distance
        self.modifier = modifier
        self.created = None
        self.payload_indexes = []
        self.upserts = []
        self.deletes = []

    def collection_exists(self, collection_name):
        return self.exists

    def create_collection(self, **options):
        self.created = options
        self.exists = True

    def get_collection(self, collection_name):
        return SimpleNamespace(
            config=SimpleNamespace(
                params=SimpleNamespace(
                    vectors={
                        "dense": models.VectorParams(
                            size=self.dimension,
                            distance=self.distance,
                        )
                    },
                    sparse_vectors={
                        "sparse": models.SparseVectorParams(modifier=self.modifier)
                    },
                )
            ),
            payload_schema={},
        )

    def create_payload_index(self, **options):
        self.payload_indexes.append(options)

    def upsert(self, **options):
        self.upserts.append(options)

    def delete(self, **options):
        self.deletes.append(options)

    def close(self):
        pass


class TestQdrantIndex(unittest.TestCase):
    def setUp(self):
        self.settings = QdrantSettings("qdrant", 6334, "", False, "knowledge_base")

    def test_creates_hybrid_collection_and_keyword_indexes(self):
        client = FakeQdrantClient()
        index = QdrantIndex(self.settings, client=client, dimension=3)

        index.ensure()

        self.assertEqual(client.created["collection_name"], "knowledge_base")
        self.assertEqual(client.created["vectors_config"]["dense"].size, 3)
        self.assertEqual(client.created["vectors_config"]["dense"].distance, models.Distance.COSINE)
        self.assertEqual(
            client.created["sparse_vectors_config"]["sparse"].modifier,
            models.Modifier.IDF,
        )
        self.assertEqual(
            [entry["field_name"] for entry in client.payload_indexes],
            ["language", "document_id", "doc_type"],
        )
        self.assertTrue(all(entry["wait"] for entry in client.payload_indexes))

    def test_rejects_existing_dimension_distance_or_modifier_mismatch(self):
        cases = (
            (FakeQdrantClient(exists=True, dimension=4), "dimension"),
            (FakeQdrantClient(exists=True, distance=models.Distance.DOT), "cosine"),
            (FakeQdrantClient(exists=True, modifier=None), "IDF modifier"),
        )
        for client, message in cases:
            with self.subTest(message=message):
                index = QdrantIndex(self.settings, client=client, dimension=3)
                with self.assertRaisesRegex(ValueError, message):
                    index.ensure()

    def test_upserts_go_compatible_vectors_payload_and_uuid(self):
        client = FakeQdrantClient(exists=True)
        index = QdrantIndex(self.settings, client=client, dimension=3)
        document = parse_document("---\ntitle: T\nversion: 1\nlanguage: en\n---\nBody text.")
        chunk = IndexedChunk(
            id="00000000-0000-5000-8000-000000000001",
            document_id=document.id,
            title=document.title,
            version=document.version,
            language=document.language,
            doc_type=document.doc_type,
            text="Body text.",
            dense=[0.1, 0.2, 0.3],
        )

        index.upsert_document(document, [chunk])
        index.delete_document(document.id)

        point = client.upserts[0]["points"][0]
        self.assertEqual(point.id, chunk.id)
        self.assertEqual(point.vector["dense"], chunk.dense)
        self.assertIsInstance(point.vector["sparse"], models.SparseVector)
        self.assertEqual(point.payload, {
            "document_id": document.id,
            "title": "T",
            "version": "1",
            "language": "en",
            "text": "Body text.",
            "doc_type": "guideline",
        })
        selector = client.deletes[0]["points_selector"]
        self.assertEqual(selector.filter.must[0].key, "document_id")
        self.assertEqual(selector.filter.must[0].match.value, document.id)

    def test_in_memory_qdrant_create_upsert_and_delete(self):
        from qdrant_client import QdrantClient

        client = QdrantClient(":memory:")
        self.addCleanup(client.close)
        index = QdrantIndex(self.settings, client=client, dimension=3)
        index.ensure()
        document = parse_document("---\ntitle: T\nversion: 1\nlanguage: en\n---\nBody text.")
        chunk = IndexedChunk(
            id="00000000-0000-5000-8000-000000000002",
            document_id=document.id,
            title=document.title,
            version=document.version,
            language=document.language,
            doc_type=document.doc_type,
            text="Body text.",
            dense=[0.1, 0.2, 0.3],
        )
        index.upsert_document(document, [chunk])
        self.assertEqual(client.count("knowledge_base").count, 1)
        index.delete_document(document.id)
        self.assertEqual(client.count("knowledge_base").count, 0)


if __name__ == "__main__":
    unittest.main()
