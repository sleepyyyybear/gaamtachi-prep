import gzip
import os
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

from pipeline.cli import build_parser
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
    return WebCollector(
        contact="crawler@example.org",
        allowed_hosts=["127.0.0.1"],
        delay_seconds=1,
        jitter_seconds=0,
        sleeper=lambda _seconds: None,
        **kwargs,
    )


class TestSitemapDiscovery(unittest.TestCase):
    def test_discovers_nested_sitemaps_and_filters_urls_without_fetching_pages(self):
        with LocalHTTPServer() as server:
            index_url = f"{server.base_url}/sitemap-index.xml"
            part_url = f"{server.base_url}/part.xml"
            allowed = f"{server.base_url}/health/article"
            robots_allowed = f"{server.base_url}/blocked/medical/article"
            disease_article = f"{server.base_url}/health/contact-dermatitis"
            server.routes.update({
                "/robots.txt": (
                    200,
                    {},
                    f"User-agent: *\nDisallow: /blocked/\nAllow: /blocked/medical/\nSitemap: {index_url}\n",
                ),
                "/sitemap-index.xml": (
                    200,
                    {"Content-Type": "application/xml"},
                    f"<sitemapindex><sitemap><loc>{part_url}</loc></sitemap></sitemapindex>",
                ),
                "/part.xml": (
                    200,
                    {"Content-Type": "application/xml"},
                    "<urlset>"
                    f"<url><loc>{allowed}</loc></url>"
                    f"<url><loc>{robots_allowed}</loc></url>"
                    f"<url><loc>{disease_article}</loc></url>"
                    f"<url><loc>{server.base_url}/blocked/other</loc></url>"
                    f"<url><loc>{server.base_url}/jobs/opening</loc></url>"
                    "<url><loc>https://not-allowed.example/article</loc></url>"
                    f"<url><loc>{allowed}</loc></url>"
                    "</urlset>",
                ),
            })

            urls = collector().discover_urls(server.base_url, max_urls=20)

            self.assertEqual(urls, [allowed, robots_allowed, disease_article])
            requested_paths = [path for path, _agent in server.requests]
            self.assertEqual(requested_paths, ["/robots.txt", "/sitemap-index.xml", "/part.xml"])
            self.assertTrue(all("GaamtachiResearchBot" in agent for _path, agent in server.requests))

    def test_uses_fallback_sitemap_and_caps_returned_urls(self):
        with LocalHTTPServer() as server:
            first = f"{server.base_url}/health/one"
            second = f"{server.base_url}/health/two"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/sitemap.xml": (
                    200,
                    {},
                    f"<urlset><url><loc>{first}</loc></url><url><loc>{second}</loc></url></urlset>",
                ),
            })

            urls = collector().discover_urls(server.base_url, max_urls=1)

            self.assertEqual(urls, [first])
            self.assertIn("/sitemap.xml", [path for path, _agent in server.requests])

    def test_rejects_site_outside_allow_list_before_network_access(self):
        with LocalHTTPServer() as server:
            web_collector = WebCollector(
                contact="crawler@example.org",
                allowed_hosts=["example.org"],
                sleeper=lambda _seconds: None,
            )
            with self.assertRaisesRegex(ValueError, "allowed list"):
                web_collector.discover_urls(server.base_url)
            self.assertEqual(server.requests, [])

    def test_requires_contact_before_network_access(self):
        with LocalHTTPServer() as server:
            web_collector = WebCollector(contact="", allowed_hosts=["127.0.0.1"])
            with self.assertRaisesRegex(ValueError, "CRAWL_CONTACT is required"):
                web_collector.discover_urls(server.base_url)
            self.assertEqual(server.requests, [])

    def test_applies_per_host_delay_and_jitter(self):
        sleeps = []
        with LocalHTTPServer() as server:
            server.routes.update({
                "/robots.txt": (
                    200,
                    {},
                    f"Sitemap: {server.base_url}/one.xml\nSitemap: {server.base_url}/two.xml\n",
                ),
                "/one.xml": (200, {}, "<urlset></urlset>"),
                "/two.xml": (200, {}, "<urlset></urlset>"),
            })
            web_collector = WebCollector(
                contact="crawler@example.org",
                allowed_hosts=["127.0.0.1"],
                delay_seconds=1,
                jitter_seconds=2,
                sleeper=sleeps.append,
                random_source=lambda: 0.5,
            )

            web_collector.discover_urls(server.base_url)

            self.assertTrue(any(seconds >= 1.8 for seconds in sleeps))

    def test_reads_gzipped_sitemap(self):
        with LocalHTTPServer() as server:
            page_url = f"{server.base_url}/health/article"
            compressed_sitemap = gzip.compress(
                f"<urlset><url><loc>{page_url}</loc></url></urlset>".encode("utf-8")
            )
            server.routes.update({
                "/robots.txt": (200, {}, f"Sitemap: {server.base_url}/sitemap.xml.gz\n"),
                "/sitemap.xml.gz": (200, {"Content-Type": "application/gzip"}, compressed_sitemap),
            })

            self.assertEqual(collector().discover_urls(server.base_url), [page_url])

    def test_stops_after_two_refusals_and_honors_retry_after_before_next_sitemap(self):
        with LocalHTTPServer() as server:
            sitemap_urls = [f"{server.base_url}/map-{index}.xml" for index in range(1, 4)]
            sitemap_hints = "".join(f"Sitemap: {url}\n" for url in sitemap_urls)
            server.routes["/robots.txt"] = (200, {}, sitemap_hints)
            for index in range(1, 4):
                server.routes[f"/map-{index}.xml"] = (403, {}, "")

            urls = collector().discover_urls(server.base_url)

            requested_paths = [path for path, _agent in server.requests]
            self.assertEqual(requested_paths.count("/map-1.xml") + requested_paths.count("/map-2.xml"), 2)
            self.assertNotIn("/map-3.xml", requested_paths)
            self.assertEqual(urls, [])

        sleeps = []
        with LocalHTTPServer() as server:
            sitemap_urls = [f"{server.base_url}/slow.xml", f"{server.base_url}/next.xml"]
            hints = "".join(f"Sitemap: {url}\n" for url in sitemap_urls)
            server.routes.update({
                "/robots.txt": (200, {}, hints),
                "/slow.xml": (503, {"Retry-After": "4"}, ""),
                "/next.xml": (200, {}, "<urlset></urlset>"),
            })
            web_collector = WebCollector(
                contact="crawler@example.org",
                allowed_hosts=["127.0.0.1"],
                delay_seconds=1,
                jitter_seconds=0,
                sleeper=sleeps.append,
            )

            web_collector.discover_urls(server.base_url)

            self.assertTrue(any(seconds >= 3.9 for seconds in sleeps))

    def test_enforces_sitemap_file_depth_and_byte_limits(self):
        with LocalHTTPServer() as server:
            server.routes["/robots.txt"] = (200, {}, f"Sitemap: {server.base_url}/level-0.xml\n")
            for index in range(4):
                server.routes[f"/level-{index}.xml"] = (
                    200,
                    {},
                    f"<sitemapindex><sitemap><loc>{server.base_url}/level-{index + 1}.xml</loc></sitemap></sitemapindex>",
                )
            with patch("pipeline.collectors.web.MAX_SITEMAP_DEPTH", 1):
                collector().discover_urls(server.base_url)
            self.assertNotIn("/level-2.xml", [path for path, _agent in server.requests])

        with LocalHTTPServer() as server:
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/sitemap.xml": (200, {}, "x" * 100),
            })
            with patch("pipeline.collectors.web.MAX_SITEMAP_BYTES", 32):
                self.assertEqual(collector().discover_urls(server.base_url), [])

        with LocalHTTPServer() as server:
            sitemap_hints = "".join(f"Sitemap: {server.base_url}/map-{i}.xml\n" for i in range(4))
            server.routes["/robots.txt"] = (200, {}, sitemap_hints)
            for index in range(4):
                server.routes[f"/map-{index}.xml"] = (200, {}, "<urlset></urlset>")
            with patch("pipeline.collectors.web.MAX_SITEMAP_FILES", 2):
                collector().discover_urls(server.base_url)
            self.assertEqual(
                sum(path.endswith(".xml") for path, _agent in server.requests),
                2,
            )

    def test_cli_writes_one_reviewable_url_per_line(self):
        with LocalHTTPServer() as server, tempfile.TemporaryDirectory() as temp_dir:
            page_url = f"{server.base_url}/health/review-me"
            server.routes.update({
                "/robots.txt": (200, {}, "User-agent: *\n"),
                "/sitemap.xml": (200, {}, f"<urlset><url><loc>{page_url}</loc></url></urlset>"),
            })
            output_path = Path(temp_dir) / "review" / "urls.txt"
            args = build_parser().parse_args([
                "discover",
                server.base_url,
                "--out-file",
                str(output_path),
            ])
            with patch.dict(os.environ, {
                "CRAWL_CONTACT": "crawler@example.org",
                "CRAWL_ALLOW_HOSTS": "127.0.0.1",
                "CRAWL_DELAY": "1s",
                "CRAWL_JITTER": "0s",
            }):
                args.func(args)

            self.assertEqual(output_path.read_text(encoding="utf-8"), page_url + "\n")
            self.assertNotIn("/health/review-me", [path for path, _agent in server.requests])


if __name__ == "__main__":
    unittest.main()