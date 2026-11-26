import json
import os
import stat
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

from pipeline.cli import build_parser, read_seed_urls
from pipeline.collectors.web import WebCollector


class LocalHTTPServer:
    def __init__(self):
        self.routes = {}
        self.requests = []
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                owner.requests.append((self.path, self.headers.get("User-Agent", "")))
                status, headers, body = owner.routes.get(self.path, (404, {}, b""))
                if isinstance(body, str):
                    body = body.encode("utf-8")
                self.send_response(status)
                for name, value in headers.items():
                    self.send_header(name, value)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, _format, *_args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.base_url = f"http://127.0.0.1:{self.server.server_port}"

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *_args):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()


def collector(**kwargs):
    config = {
        "contact": "crawler@example.org",
        "allowed_hosts": ["127.0.0.1"],
        "delay_seconds": 1,
        "jitter_seconds": 0,
        "sleeper": lambda _seconds: None,
    }
    config.update(kwargs)
    return WebCollector(**config)


def article_page(title="Hướng dẫn chăm sóc sức khỏe", language="vi-VN"):
    text = "Thông tin y tế cần được trao đổi với nhân viên y tế và áp dụng theo hướng dẫn phù hợp. " * 8
    return (
        f'<html lang="{language}"><head><title>{title} | Bệnh viện</title></head><body>'
        "<nav>Điều hướng không liên quan</nav>"
        "<main><article><h1>Hướng dẫn chăm sóc sức khỏe</h1>"
        f"<p>{text}</p>"
        "<h2>Khi nào cần tư vấn</h2><ul><li>Trao đổi với bác sĩ</li><li>Theo dõi triệu chứng</li></ul>"
        "<table><tr><th>Thuốc</th><th>Liều</th></tr><tr><td>Thuốc mẫu</td><td>500 mg</td></tr></table>"
        '<p><a href="/linked-page">Thông tin liên quan</a></p>'
        "</article></main><footer>Hotline 0901234567</footer></body></html>"
    )


class TestWebCollector(unittest.TestCase):
    def test_extracts_markdown_and_writes_quarantined_raw_file_resumably(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            page_url = f"{server.base_url}/health/article"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/health/article": (200, {"Content-Type": "text/html; charset=utf-8"}, article_page()),
            })
            web_collector = collector()
            out_dir = Path(temp_dir) / "raw"

            saved = web_collector.crawl_list([page_url], out_dir)

            self.assertEqual(len(saved), 1)
            raw_file = saved[0]
            self.assertEqual(raw_file.name, "127-0-0-1-health-article.raw")
            self.assertEqual(stat.S_IMODE(raw_file.stat().st_mode), 0o644)
            raw = raw_file.read_text(encoding="utf-8")
            self.assertTrue(raw.startswith("---\nsource: "))
            self.assertIn(f"source: {json.dumps(page_url, ensure_ascii=False)}", raw)
            self.assertIn('title: "Hướng dẫn chăm sóc sức khỏe"', raw)
            self.assertIn("retrieved: 20", raw)
            self.assertIn("language: vi", raw)
            self.assertIn(
                "notice: \"Raw crawl material for review. Do not ingest. The page belongs to its publisher.\"",
                raw,
            )
            self.assertNotIn("doc_type:", raw)
            self.assertNotIn("license:", raw)
            self.assertIn("# Hướng dẫn chăm sóc sức khỏe", raw)
            self.assertIn("## Khi nào cần tư vấn", raw)
            self.assertIn("- Trao đổi với bác sĩ", raw)
            self.assertIn("500 mg", raw)
            self.assertNotIn("Điều hướng không liên quan", raw)
            self.assertNotIn("0901234567", raw)
            self.assertEqual(
                [path for path, _agent in server.requests],
                ["/robots.txt", "/health/article"],
            )
            self.assertTrue(
                all("GaamtachiResearchBot (+crawler@example.org)" == agent for _path, agent in server.requests)
            )
            long_file_name = web_collector._raw_filename(f"{server.base_url}/{'medical-' * 30}")
            self.assertLessEqual(len(long_file_name), 90)
            self.assertRegex(long_file_name, r"^[a-z0-9-]+\.raw$")

            request_count = len(server.requests)
            self.assertEqual(web_collector.crawl_list([page_url], out_dir), [])
            self.assertEqual(len(server.requests), request_count)

    def test_checks_robots_before_fetch_and_honors_allow_override(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            blocked_url = f"{server.base_url}/blocked/private"
            allowed_url = f"{server.base_url}/blocked/medical/article"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\nDisallow: /blocked/\nAllow: /blocked/medical/\n"),
                "/blocked/private": (200, {"Content-Type": "text/html"}, article_page()),
                "/blocked/medical/article": (200, {"Content-Type": "text/html"}, article_page()),
            })

            saved = collector().crawl_list([blocked_url, allowed_url], Path(temp_dir))

            self.assertEqual(len(saved), 1)
            self.assertEqual(
                [path for path, _agent in server.requests],
                ["/robots.txt", "/blocked/medical/article"],
            )

    def test_rejects_non_allowlisted_urls_before_network_access(self):
        with LocalHTTPServer() as server:
            web_collector = collector(allowed_hosts=["example.org"])

            self.assertIsNone(web_collector.crawl_url(f"{server.base_url}/health/article"))
            self.assertEqual(server.requests, [])

    def test_skips_oversized_pages(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            page_url = f"{server.base_url}/health/large"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/health/large": (200, {"Content-Type": "text/html"}, article_page()),
            })
            with patch("pipeline.collectors.web.MAX_PAGE_BYTES", 128):
                saved = collector().crawl_list([page_url], Path(temp_dir))

            self.assertEqual(saved, [])
            self.assertEqual(list(Path(temp_dir).glob("*.raw")), [])

    def test_stops_after_two_refusals_without_retrying_or_following_links(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            urls = [f"{server.base_url}/health/page-{index}" for index in range(1, 4)]
            server.routes["/robots.txt"] = (200, {}, "User-agent: *\n")
            for index in range(1, 4):
                server.routes[f"/health/page-{index}"] = (403, {}, "")

            saved = collector().crawl_list(urls, Path(temp_dir))

            requested_paths = [path for path, _agent in server.requests]
            self.assertEqual(saved, [])
            self.assertEqual(
                requested_paths.count("/health/page-1") + requested_paths.count("/health/page-2"),
                2,
            )
            self.assertNotIn("/health/page-3", requested_paths)

    def test_news_filter_skips_titles_but_keeps_medical_content(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            page_url = f"{server.base_url}/health/article"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/health/article": (
                    200,
                    {"Content-Type": "text/html"},
                    article_page("Grand opening of the new hospital"),
                ),
            })

            self.assertEqual(collector().crawl_list([page_url], Path(temp_dir)), [])
            self.assertEqual(
                [path for path, _agent in server.requests],
                ["/robots.txt", "/health/article"],
            )

    def test_custom_news_words_are_whole_word_matched_and_www_hosts_are_allowed(self):
        with patch.dict(os.environ, {"CRAWL_SKIP_WORDS": "research release"}):
            web_collector = WebCollector(
                contact="crawler@example.org",
                allowed_hosts=["example.org"],
                sleeper=lambda _seconds: None,
            )

        self.assertTrue(web_collector._allowed_host("www.example.org"))
        self.assertIn(
            "research release",
            web_collector._news_reason(
                "https://example.org/health/article",
                "Research release for clinicians",
            ),
        )
        self.assertEqual(
            web_collector._news_reason("https://example.org/health/article", "Research releases for clinicians"),
            "",
        )

    def test_honors_retry_after_without_retrying_the_refused_page(self):
        sleeps = []
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            refused_url = f"{server.base_url}/health/slow"
            accepted_url = f"{server.base_url}/health/next"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/health/slow": (503, {"Retry-After": "2"}, ""),
                "/health/next": (200, {"Content-Type": "text/html"}, article_page()),
            })

            saved = collector(sleeper=sleeps.append).crawl_list(
                [refused_url, accepted_url],
                Path(temp_dir),
            )

            self.assertEqual(len(saved), 1)
            requested_paths = [path for path, _agent in server.requests]
            self.assertEqual(requested_paths.count("/health/slow"), 1)
            self.assertIn("/health/next", requested_paths)
            self.assertTrue(any(seconds >= 1.9 for seconds in sleeps))

    def test_cli_accepts_reviewed_text_url_list_and_seed_reader_keeps_json_support(self):
        url = "https://example.org/health/article"
        with tempfile.TemporaryDirectory() as temp_dir:
            temp_path = Path(temp_dir)
            text_file = temp_path / "urls.txt"
            text_file.write_text(f"# manually reviewed\n{url}\n\n", encoding="utf-8")
            self.assertEqual(read_seed_urls(text_file), [url])

            json_file = temp_path / "seeds.json"
            json_file.write_text(json.dumps({"urls": [url]}), encoding="utf-8")
            self.assertEqual(read_seed_urls(json_file), [url])

            json_list_file = temp_path / "seeds-list.json"
            json_list_file.write_text(json.dumps([url]), encoding="utf-8")
            self.assertEqual(read_seed_urls(json_list_file), [url])

    def test_crawl_cli_reads_text_review_list(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            page_url = f"{server.base_url}/health/article"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/health/article": (200, {"Content-Type": "text/html"}, article_page()),
            })
            input_path = Path(temp_dir) / "urls.txt"
            input_path.write_text(page_url + "\n", encoding="utf-8")
            output_dir = Path(temp_dir) / "raw"
            args = build_parser().parse_args([
                "crawl",
                "--seed-file",
                str(input_path),
                "--out-dir",
                str(output_dir),
            ])

            with patch.dict(os.environ, {
                "CRAWL_CONTACT": "crawler@example.org",
                "CRAWL_ALLOW_HOSTS": "127.0.0.1",
                "CRAWL_DELAY": "1s",
                "CRAWL_JITTER": "0s",
            }):
                args.func(args)

            self.assertEqual(len(list(output_dir.glob("*.raw"))), 1)
            self.assertNotIn("/linked-page", [path for path, _agent in server.requests])


if __name__ == "__main__":
    unittest.main()