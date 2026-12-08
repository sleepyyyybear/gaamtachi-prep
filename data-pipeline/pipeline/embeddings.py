"""Configured OpenAI-compatible and Google Gen AI passage embeddings."""

from dataclasses import dataclass
import math
import os


def _env_bool(name: str, default: bool) -> bool:
    value = os.getenv(name)
    if value is None or not value.strip():
        return default
    normalized = value.strip().lower()
    if normalized in {"true", "1", "t"}:
        return True
    if normalized in {"false", "0", "f"}:
        return False
    raise ValueError(f"{name} must be a boolean")


@dataclass(frozen=True)
class EmbeddingSettings:
    provider: str
    model: str
    dimension: int
    send_dimensions: bool
    input_type_mode: str
    api_key: str
    base_url: str = ""
    passage_task_type: str = ""

    @classmethod
    def from_environment(cls):
        provider = os.getenv("EMBED_PROVIDER", "openai").strip() or "openai"
        model = os.getenv("EMBED_MODEL", "").strip()
        try:
            dimension = int(os.getenv("EMBED_DIM", "0"))
        except ValueError:
            raise ValueError("EMBED_DIM must be a positive integer") from None
        mode = os.getenv("EMBED_INPUT_TYPE_MODE", "field").strip() or "field"
        if provider not in {"openai", "googleai"}:
            raise ValueError("EMBED_PROVIDER must be openai or googleai")
        if not model:
            raise ValueError("EMBED_MODEL is required")
        if dimension < 1:
            raise ValueError("EMBED_DIM must be a positive integer")
        if mode not in {"field", "suffix", "none"}:
            raise ValueError("EMBED_INPUT_TYPE_MODE must be field, suffix or none")

        if provider == "openai":
            api_key = os.getenv("EMBED_API_KEY", "").strip()
            base_url = os.getenv("EMBED_BASE_URL", "").strip()
            if not api_key or not base_url:
                raise ValueError("EMBED_API_KEY and EMBED_BASE_URL are required for openai embeddings")
            task_type = ""
        else:
            api_key = os.getenv("GEMINI_API_KEY", "").strip()
            base_url = os.getenv("GEMINI_BASE_URL", "").strip()
            if not api_key:
                raise ValueError("GEMINI_API_KEY is required for googleai embeddings")
            task_type = os.getenv("EMBED_PASSAGE_TASK_TYPE", "").strip()

        return cls(
            provider=provider,
            model=model,
            dimension=dimension,
            send_dimensions=_env_bool("EMBED_SEND_DIMENSIONS", True),
            input_type_mode=mode,
            api_key=api_key,
            base_url=base_url,
            passage_task_type=task_type,
        )


class PassageEmbedder:
    def __init__(self, settings: EmbeddingSettings, client=None):
        self.settings = settings
        self.client = client

    @property
    def dimension(self):
        return self.settings.dimension

    def _client(self):
        if self.client is not None:
            return self.client
        if self.settings.provider == "openai":
            from openai import OpenAI

            self.client = OpenAI(
                api_key=self.settings.api_key,
                base_url=self.settings.base_url,
                max_retries=2,
            )
        else:
            from google import genai
            from google.genai import types

            options = types.HttpOptions(base_url=self.settings.base_url) if self.settings.base_url else None
            self.client = genai.Client(api_key=self.settings.api_key, http_options=options)
        return self.client

    def embed_passages(self, texts: list[str]) -> list[list[float]]:
        if not texts:
            return []
        try:
            if self.settings.provider == "openai":
                vectors = self._embed_openai(texts)
            else:
                vectors = self._embed_google(texts)
        except Exception:
            raise RuntimeError(f"{self.settings.provider} embedding request failed") from None

        if len(vectors) != len(texts):
            raise ValueError(
                f"embedding provider returned {len(vectors)} vectors for {len(texts)} passages"
            )
        checked = []
        for index, vector in enumerate(vectors):
            if len(vector) != self.dimension:
                raise ValueError(
                    f"embedding {index} has {len(vector)} dimensions, EMBED_DIM is {self.dimension}"
                )
            values = [float(value) for value in vector]
            if any(not math.isfinite(value) for value in values):
                raise ValueError(f"embedding {index} contains a non-finite value")
            checked.append(values)
        return checked

    def _embed_openai(self, texts: list[str]) -> list[list[float]]:
        model = self.settings.model.removeprefix("embed/")
        if self.settings.input_type_mode == "suffix":
            model += "-passage"
        options = {}
        if self.settings.send_dimensions:
            options["dimensions"] = self.dimension
        if self.settings.input_type_mode == "field":
            options["extra_body"] = {"input_type": "passage", "truncate": "END"}
        response = self._client().embeddings.create(model=model, input=texts, **options)
        data = sorted(response.data, key=lambda item: item.index)
        return [item.embedding for item in data]

    def _embed_google(self, texts: list[str]) -> list[list[float]]:
        from google.genai import types

        model = self.settings.model.removeprefix("googleai/")
        config_values = {}
        if self.settings.send_dimensions:
            config_values["output_dimensionality"] = self.dimension
        if self.settings.passage_task_type:
            config_values["task_type"] = self.settings.passage_task_type
        config = types.EmbedContentConfig(**config_values)
        response = self._client().models.embed_content(
            model=model,
            contents=texts,
            config=config,
        )
        return [embedding.values for embedding in response.embeddings]

    def close(self):
        if self.client is not None and hasattr(self.client, "close"):
            self.client.close()