import json
import os
import tempfile
import unittest
from argparse import Namespace
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

from pipeline.cli import build_parser, cmd_seed_all
from pipeline.corpus_compat import parse_document
from pipeline.models import Document
from pipeline.processors.translation import GeminiTranslator


class FakeModels:
    def __init__(self, response):
        self.response = response
        self.calls = []

    def generate_content(self, **kwargs):
        self.calls.append(kwargs)
        return SimpleNamespace(text=self.response)


class FakeTranslator:
    model = "test-model"

    def __init__(self):
        self.calls = 0

    def translate(self, document):
        self.calls += 1
        target_language = "vi" if document.language == "en" else "en"
        return Document(
            id=f"{document.id}_{target_language}",
            title=f"Translated {document.title}",
            source=document.source,
            doc_type=document.doc_type,
            license=document.license,
            permission_status=document.permission_status,
            language=target_language,
            content=f"Translated content: {document.content}",
            metadata={
                "translation_of": document.id,
                "translation_provider": "google-ai-studio",
                "translation_model": self.model,
                "translation_source_checksum": GeminiTranslator.source_checksum(document),
            },
        )

    def close(self):
        pass


class TestGeminiTranslator(unittest.TestCase):
    def test_creates_counterpart_and_requests_json(self):
        models = FakeModels(json.dumps({"title": "Hướng dẫn", "content": "Nội dung."}))
        translator = GeminiTranslator(client=SimpleNamespace(models=models), model="test-model")
        document = Document(
            id="article-en",
            title="A guide",
            source="https://example.test/guide",
            language="en-US",
            content="# Care\n\nTake 500 mg.",
        )

        translated = translator.translate(document)

        self.assertEqual(translated.language, "vi")
        self.assertEqual(translated.title, "Hướng dẫn")
        self.assertEqual(translated.metadata["translation_of"], "article-en")
        self.assertEqual(translated.metadata["translation_model"], "test-model")
        self.assertEqual(len(models.calls), 1)
        self.assertIn("Vietnamese", models.calls[0]["config"]["system_instruction"])
        self.assertEqual(models.calls[0]["config"]["response_mime_type"], "application/json")

    def test_skips_unsupported_languages(self):
        models = FakeModels("{}")
        translator = GeminiTranslator(client=SimpleNamespace(models=models))
        document = Document(id="article-fr", title="Guide", source="publisher", language="fr")

        self.assertIsNone(translator.translate(document))
        self.assertEqual(models.calls, [])

    def test_rejects_malformed_translation_json(self):
        translator = GeminiTranslator(client=SimpleNamespace(models=FakeModels("not JSON")))
        document = Document(id="article-en", title="Guide", source="publisher", language="en")

        with self.assertRaisesRegex(RuntimeError, "invalid translation JSON"):
            translator.translate(document)

    def test_translation_requires_api_key_without_injected_client(self):
        with patch.dict(os.environ, {"GEMINI_API_KEY": ""}):
            with self.assertRaisesRegex(ValueError, "GEMINI_API_KEY"):
                GeminiTranslator()


class TestTranslatedSeedAll(unittest.TestCase):
    def test_seed_all_exports_translated_pairs_without_changing_sources(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            curated = root / "curated"
            curated.mkdir()
            source_files = {
                "vietnamese.md": self._markdown("Hướng dẫn", "vi", "Nội dung tiếng Việt."),
                "english.md": self._markdown("A guide", "en", "English content."),
            }
            for name, content in source_files.items():
                (curated / name).write_text(content, encoding="utf-8")

            export_inputs = []

            def export_database(input_dir, _db_file):
                export_inputs.append(sorted(path.name for path in input_dir.glob("*.md")))
                return len(export_inputs[-1]), 0

            args = Namespace(
                input_dir=str(curated),
                backend_corpus=str(root / "backend-corpus"),
                corpus_sqlite=str(root / "corpus.sqlite"),
                mobile_zvec=None,
                translate=True,
                translation_dir=str(root / "translations"),
            )
            translator = FakeTranslator()
            with (
                patch("pipeline.cli._make_translator", return_value=translator),
                patch("pipeline.cli.SqliteCorpusDistributor.export_database", side_effect=export_database),
            ):
                cmd_seed_all(args)
                cmd_seed_all(args)

            expected_files = [
                "english-vi.md",
                "english.md",
                "vietnamese-en.md",
                "vietnamese.md",
            ]
            self.assertEqual(export_inputs, [expected_files, expected_files])
            self.assertEqual(translator.calls, 2)
            self.assertEqual(
                {path.name for path in (root / "backend-corpus").glob("*.md")},
                set(expected_files),
            )
            self.assertEqual(
                {path.read_text(encoding="utf-8") for path in curated.glob("*.md")},
                set(source_files.values()),
            )
            translated_vi = parse_document(
                (root / "translations" / "english-vi.md").read_text(encoding="utf-8")
            )
            self.assertEqual(translated_vi.language, "vi")
            self.assertIn("Translated content", translated_vi.body)

    def test_seed_all_does_not_translate_existing_language_siblings(self):
        with tempfile.TemporaryDirectory() as temp_dir:
            root = Path(temp_dir)
            curated = root / "curated"
            curated.mkdir()
            (curated / "guide-en.md").write_text(
                self._markdown("A guide", "en", "English content."), encoding="utf-8"
            )
            (curated / "guide-vi.md").write_text(
                self._markdown("Hướng dẫn", "vi", "Nội dung tiếng Việt."), encoding="utf-8"
            )
            args = Namespace(
                input_dir=str(curated),
                backend_corpus=str(root / "backend-corpus"),
                corpus_sqlite=str(root / "corpus.sqlite"),
                mobile_zvec=None,
                translate=True,
                translation_dir=str(root / "translations"),
            )
            translator = FakeTranslator()
            with (
                patch("pipeline.cli._make_translator", return_value=translator),
                patch(
                    "pipeline.cli.SqliteCorpusDistributor.export_database",
                    return_value=(2, 0),
                ),
            ):
                cmd_seed_all(args)

            self.assertEqual(translator.calls, 0)
            self.assertFalse((root / "translations").exists())

    @staticmethod
    def _markdown(title, language, content):
        return (
            "---\n"
            f"title: {title}\n"
            "source: test publisher\n"
            "doc_type: education\n"
            "license: CC-BY\n"
            "permission_status: cleared\n"
            f"language: {language}\n"
            "---\n\n"
            f"{content}\n"
        )


class TestTranslationFlags(unittest.TestCase):
    def test_translation_flag_is_available_on_supported_commands(self):
        parser = build_parser()
        crawl = parser.parse_args(["crawl", "--seed-file", "seeds.txt", "--translate"])
        pubmed = parser.parse_args(["pubmed", "--term", "HIV", "--translate"])
        books = parser.parse_args(["books", "--input-dir", "books", "--translate"])
        seed_all = parser.parse_args(["seed-all", "--translate"])

        self.assertTrue(crawl.translate)
        self.assertTrue(pubmed.translate)
        self.assertTrue(books.translate)
        self.assertTrue(seed_all.translate)
        self.assertEqual(seed_all.translation_dir, "data/translations")


if __name__ == "__main__":
    unittest.main()