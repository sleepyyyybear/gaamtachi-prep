"""Official Qdrant client integration for the Go advisor's hybrid collection."""

from dataclasses import dataclass
import os

from .corpus_compat import CorpusDocument, IndexedChunk
from .embeddings import _env_bool
from .sparse_compat import document_vector

DENSE_VECTOR_NAME = "dense"
SPARSE_VECTOR_NAME = "sparse"
PAYLOAD_INDEX_FIELDS = ("language", "document_id", "doc_type")


@dataclass(frozen=True)
class QdrantSettings:
    host: str
    grpc_port: int
    api_key: str
    tls: bool
    collection: str
    http_port: int = 6333

    @classmethod
    def from_environment(cls):
        host = os.getenv("QDRANT_HOST", "localhost").strip() or "localhost"
        collection = os.getenv("QDRANT_COLLECTION", "knowledge_base").strip() or "knowledge_base"
        try:
            grpc_port = int(os.getenv("QDRANT_GRPC_PORT", "6334"))
            http_port = int(os.getenv("QDRANT_HTTP_PORT", "6333"))
        except ValueError:
            raise ValueError("QDRANT_HTTP_PORT and QDRANT_GRPC_PORT must be integers") from None
        if not 1 <= grpc_port <= 65535 or not 1 <= http_port <= 65535:
            raise ValueError("QDRANT_HTTP_PORT and QDRANT_GRPC_PORT must be between 1 and 65535")
        return cls(
            host=host,
            grpc_port=grpc_port,
            api_key=os.getenv("QDRANT_API_KEY", "").strip(),
            tls=_env_bool("QDRANT_TLS", False),
            collection=collection,
            http_port=http_port,
        )


class QdrantIndex:
    def __init__(self, settings: QdrantSettings, client=None, dimension: int | None = None):
        if dimension is None:
            try:
                dimension = int(os.getenv("EMBED_DIM", "0"))
            except ValueError:
                raise ValueError("EMBED_DIM must be a positive integer") from None
        if dimension < 1:
            raise ValueError("EMBED_DIM must be a positive integer")
        self.settings = settings
        self.dimension = dimension
        if client is None:
            from qdrant_client import QdrantClient

            client = QdrantClient(
                host=settings.host,
                port=settings.http_port,
                grpc_port=settings.grpc_port,
                api_key=settings.api_key or None,
                https=settings.tls,
                prefer_grpc=True,
            )
        self.client = client

    @classmethod
    def from_environment(cls, dimension: int | None = None):
        return cls(QdrantSettings.from_environment(), dimension=dimension)

    def ensure(self) -> None:
        from qdrant_client import models

        if not self.client.collection_exists(collection_name=self.settings.collection):
            try:
                self.client.create_collection(
                    collection_name=self.settings.collection,
                    vectors_config={
                        DENSE_VECTOR_NAME: models.VectorParams(
                            size=self.dimension,
                            distance=models.Distance.COSINE,
                        )
                    },
                    sparse_vectors_config={
                        SPARSE_VECTOR_NAME: models.SparseVectorParams(
                            modifier=models.Modifier.IDF,
                        )
                    },
                )
            except Exception:
                if not self.client.collection_exists(collection_name=self.settings.collection):
                    raise RuntimeError("could not create the Qdrant advisor collection") from None

        info = self.client.get_collection(collection_name=self.settings.collection)
        self._validate_collection(info, models)
        self._ensure_payload_indexes(info, models)

    def _validate_collection(self, info, models) -> None:
        params = getattr(getattr(info, "config", None), "params", None)
        vectors = getattr(params, "vectors", None)
        if not isinstance(vectors, dict) or DENSE_VECTOR_NAME not in vectors:
            raise ValueError("Qdrant collection must define the named dense vector")
        dense = vectors[DENSE_VECTOR_NAME]
        if dense.size != self.dimension:
            raise ValueError(
                f"Qdrant dense vector dimension is {dense.size}; EMBED_DIM is {self.dimension}"
            )
        if dense.distance != models.Distance.COSINE:
            raise ValueError("Qdrant dense vector must use cosine distance")

        sparse_vectors = getattr(params, "sparse_vectors", None) or {}
        sparse = sparse_vectors.get(SPARSE_VECTOR_NAME)
        if sparse is None or sparse.modifier != models.Modifier.IDF:
            raise ValueError("Qdrant collection must define the sparse vector with the IDF modifier")

    def _ensure_payload_indexes(self, info, models) -> None:
        payload_schema = getattr(info, "payload_schema", None) or {}
        for field in PAYLOAD_INDEX_FIELDS:
            existing = payload_schema.get(field)
            if existing is not None:
                field_type = getattr(existing, "data_type", existing)
                if field_type != models.PayloadSchemaType.KEYWORD:
                    raise ValueError(f"Qdrant payload index {field!r} must use keyword type")
                continue
            self.client.create_payload_index(
                collection_name=self.settings.collection,
                field_name=field,
                field_schema=models.PayloadSchemaType.KEYWORD,
                wait=True,
            )

    def upsert_document(self, document: CorpusDocument, chunks: list[IndexedChunk]) -> None:
        if not chunks:
            return
        from qdrant_client import models

        points = []
        for chunk in chunks:
            if len(chunk.dense) != self.dimension:
                raise ValueError(
                    f"chunk {chunk.id}: vector has {len(chunk.dense)} dimensions, "
                    f"collection has {self.dimension}"
                )
            sparse = document_vector(f"{chunk.title} {chunk.text}")
            points.append(
                models.PointStruct(
                    id=chunk.id,
                    vector={
                        DENSE_VECTOR_NAME: chunk.dense,
                        SPARSE_VECTOR_NAME: models.SparseVector(
                            indices=sparse.indices,
                            values=sparse.values,
                        ),
                    },
                    payload={
                        "document_id": chunk.document_id,
                        "title": chunk.title,
                        "version": chunk.version,
                        "language": chunk.language,
                        "text": chunk.text,
                        "doc_type": chunk.doc_type,
                    },
                )
            )
        self.client.upsert(
            collection_name=self.settings.collection,
            points=points,
            wait=True,
        )

    def delete_document(self, document_id: str) -> None:
        from qdrant_client import models

        self.client.delete(
            collection_name=self.settings.collection,
            points_selector=models.FilterSelector(
                filter=models.Filter(
                    must=[
                        models.FieldCondition(
                            key="document_id",
                            match=models.MatchValue(value=document_id),
                        )
                    ]
                )
            ),
            wait=True,
        )

    def close(self) -> None:
        self.client.close()
