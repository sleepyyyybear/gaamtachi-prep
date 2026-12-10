from __future__ import annotations

import hashlib
import json
import logging
import os
import random
import re
import time
import unicodedata
import xml.etree.ElementTree as ET
import zlib
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple
from urllib.parse import unquote, urljoin, urlsplit

from ..models import DocType, Document, PermissionStatus

logger = logging.getLogger(__name__)

DEFAULT_ALLOWED_HOSTS = (
    "tamanhhospital.vn",
    "vinmec.com",
    "hoanmy.com",
    "benhnhietdoi.vn",
    "benhviennhandan115.com",
    "luatvietnam.vn",
    "caselaw.vn",
    "kcb.vn",
    "bachmai.gov.vn",
    "choray.vn",
    "nhidong.org.vn",
    "tudu.com.vn",
    "nhp.org.vn",
    "who.int",
    "cdc.gov",
    "medlineplus.gov",
    "niaid.nih.gov",
    "fda.gov",
    "ecdc.europa.eu",
    "ema.europa.eu",
    "health.gov.au",
    "healthdirect.gov.au",
)
CRAWLER_NAME = "GaamtachiResearchBot"
MAX_PAGE_BYTES = 2 << 20
MAX_SITEMAP_FILES = 300
MAX_SITEMAP_DEPTH = 3
MAX_SITEMAP_BYTES = 20 << 20
MAX_ROBOTS_BYTES = 512 << 10
MAX_RETRY_AFTER_SECONDS = 10 * 60
DEFAULT_MAX_URLS = 500
MAX_DISCOVERED_URLS = 5000
RAW_NOTICE = "Raw crawl material for review. Do not ingest. The page belongs to its publisher."
SKIP_PATH_WORDS = (
    "tuyen-dung", "tuyen-sinh", "tuyen-bac-si", "viec-lam", "careers", "jobs", "students",
    "dau-thau", "moi-thau", "thu-moi", "tenders", "khuyen-mai", "promotions", "uu-dai", "bang-gia",
    "gia-dich-vu", "prices", "goi-kham", "dat-lich", "booking", "dang-ky-kham", "gio-hang",
    "dang-nhap", "dang-ky-tai-khoan", "accounts", "voucher", "lien-he", "contact", "gioi-thieu",
    "about", "doi-ngu-bac-si", "doi-ngu-chuyen-gia", "gioi-thieu-bac-si", "doctor-directory", "co-so-vat-chat",
    "lich-lam-viec", "lich-kham", "quy-trinh-kham", "huong-dan-kham-benh", "so-do-benh-vien",
    "su-kien", "events", "thong-bao", "announcements", "cong-dong", "community", "tin-hoat-dong",
    "hoat-dong-cong-dong", "hoat-dong-benh-vien", "tin-tuc-su-kien", "bao-chi", "truyen-thong",
    "thong-cao-bao-chi", "thu-vien-anh", "thu-vien-video", "gallery", "media", "chinh-sach",
    "dieu-khoan", "legal", "sitemap", "quy-che",
)
SKIP_TITLE_WORDS = (
    "hưởng ứng", "chào mừng", "kỷ niệm", "lễ", "chúc mừng", "mừng xuân", "mừng đảng", "ngày hội",
    "gặp mặt", "tri ân", "tổng kết công tác", "tổng kết năm", "báo cáo kết quả hoạt động", "phát động",
    "đại hội", "khai trương", "khánh thành", "khởi công", "động thổ", "ra mắt", "đưa vào hoạt động",
    "đi vào hoạt động", "thành lập", "chi nhánh", "cơ sở mới", "nâng cấp hệ thống", "chuyển đổi số",
    "phần mềm", "ký kết", "hợp tác chiến lược", "hợp tác toàn diện", "hợp tác quốc tế", "bản ghi nhớ",
    "liên kết", "bắt tay", "mou", "memorandum", "vinh danh", "giải thưởng", "khen thưởng", "bằng khen",
    "huân chương", "danh hiệu", "xếp hạng", "bình chọn", "đạt chứng nhận", "chứng nhận jci", "đạt chuẩn",
    "từ thiện", "quyên góp", "tặng quà", "trao tặng", "thiện nguyện", "tình nguyện", "khám bệnh miễn phí",
    "khám miễn phí", "phát thuốc miễn phí", "đồng hành cùng", "mùa hè xanh", "về nguồn", "tặng sữa",
    "đoàn công tác", "đón tiếp", "thăm và làm việc", "thăm và tặng", "làm việc với", "bộ trưởng",
    "thứ trưởng", "bổ nhiệm", "nhậm chức", "nghỉ hưu", "giám đốc bệnh viện", "hội thảo", "hội nghị",
    "tập huấn", "tọa đàm", "giao lưu", "livestream", "talkshow", "hội thi", "cuộc thi", "giải chạy",
    "giải bóng", "văn nghệ", "hội diễn", "lễ tốt nghiệp", "khai giảng", "bế giảng", "ưu đãi", "khuyến mãi",
    "khuyến mại", "giảm giá", "combo", "voucher", "mua 1 tặng 1", "bốc thăm", "trúng thưởng", "quà tặng",
    "gói khám", "bảng giá", "đặt lịch", "tuyển dụng", "tuyển sinh", "tuyển bác sĩ", "thông báo tuyển",
    "đấu thầu", "mời thầu", "thư mời", "lịch nghỉ", "lịch làm việc", "thông báo nghỉ", "thay đổi giờ",
    "tạm ngưng khám", "tạm dừng khám", "chuyển địa điểm", "họp báo", "thông cáo báo chí", "báo chí nói về",
    "lên sóng", "cứu sống", "kỳ tích", "phẫu thuật thành công", "thành công ca", "press release", "ceremony",
    "anniversary", "grand opening", "awarded", "signing", "partnership", "promotion", "discount",
    "recruitment", "career", "job opening", "charity", "livestream",
)
VIETNAMESE_HOSTS = {
    "tamanhhospital.vn", "vinmec.com", "hoanmy.com", "benhnhietdoi.vn", "benhviennhandan115.com",
    "luatvietnam.vn", "caselaw.vn", "kcb.vn", "bachmai.gov.vn", "choray.vn", "nhidong.org.vn",
    "tudu.com.vn", "nhp.org.vn",
}
ENGLISH_HOSTS = {
    "who.int", "cdc.gov", "medlineplus.gov", "niaid.nih.gov", "fda.gov", "ecdc.europa.eu",
    "ema.europa.eu", "health.gov.au", "healthdirect.gov.au",
}


class _RobotsRules:
    def __init__(self, allow: Sequence[str] = (), disallow: Sequence[str] = ()):
        self.allow = tuple(allow)
        self.disallow = tuple(disallow)

    def allows(self, path: str) -> bool:
        best_length = -1
        allowed = True
        for rule in self.disallow:
            if rule and path.startswith(rule) and len(rule) > best_length:
                best_length = len(rule)
                allowed = False
        for rule in self.allow:
            if rule and path.startswith(rule) and len(rule) >= best_length:
                best_length = len(rule)
                allowed = True
        return allowed


def _parse_robots(content: str) -> _RobotsRules:
    groups = []
    current = None
    last_was_agent = False
    for line in content.splitlines():
        line = line.split("#", 1)[0]
        if ":" not in line:
            continue
        key, value = (part.strip() for part in line.split(":", 1))
        key = key.lower()
        if key == "user-agent":
            if not last_was_agent or current is None:
                current = {"agents": [], "allow": [], "disallow": []}
                groups.append(current)
            current["agents"].append(value.lower())
            last_was_agent = True
            continue
        if current is not None and key in ("allow", "disallow"):
            current[key].append(value)
        last_was_agent = False

    wildcard = None
    for group in groups:
        if any(agent != "*" and agent in CRAWLER_NAME.lower() for agent in group["agents"]):
            return _RobotsRules(group["allow"], group["disallow"])
        if "*" in group["agents"] and wildcard is None:
            wildcard = group
    if wildcard:
        return _RobotsRules(wildcard["allow"], wildcard["disallow"])
    return _RobotsRules()


def _sitemap_hints(content: str, origin: str) -> List[str]:
    hints = []
    for line in content.splitlines():
        line = line.split("#", 1)[0]
        if ":" not in line:
            continue
        key, value = (part.strip() for part in line.split(":", 1))
        if key.lower() == "sitemap" and value:
            hints.append(urljoin(origin + "/", value))
    return hints


class WebCollector:
    """Polite web crawler that extracts health content into raw isolated files."""

    def __init__(
        self,
        delay_seconds: Optional[float] = None,
        user_agent: str = "GaamtachiHealthBot/1.0 (+https://gamatachi.org/bot)",
        timeout: float = 30.0,
        *,
        contact: Optional[str] = None,
        allowed_hosts: Optional[Sequence[str]] = None,
        jitter_seconds: Optional[float] = None,
        skip_words: Optional[Sequence[str]] = None,
        max_page_bytes: Optional[int] = None,
        sleeper=None,
        random_source=None,
    ):
        self.contact = (contact if contact is not None else os.environ.get("CRAWL_CONTACT", "")).strip()
        if allowed_hosts is None:
            extra_hosts = os.environ.get("CRAWL_ALLOW_HOSTS", "").split(",")
            allowed_hosts = (*DEFAULT_ALLOWED_HOSTS, *extra_hosts)
        self.allowed_hosts = {
            self._normalize_host(host)
            for host in allowed_hosts
            if self._normalize_host(host)
        }
        configured_delay = delay_seconds if delay_seconds is not None else os.environ.get("CRAWL_DELAY", "3s")
        self.delay = max(1.0, self._parse_duration(configured_delay, "CRAWL_DELAY"))
        configured_jitter = jitter_seconds if jitter_seconds is not None else os.environ.get("CRAWL_JITTER")
        self.jitter = (
            max(0.0, self._parse_duration(configured_jitter, "CRAWL_JITTER"))
            if configured_jitter is not None
            else self.delay
        )
        self.user_agent = user_agent
        self.timeout = timeout
        configured_skip_words = (
            skip_words
            if skip_words is not None
            else os.environ.get("CRAWL_SKIP_WORDS", "").split(",")
        )
        self.skip_words = tuple(word.strip().lower() for word in configured_skip_words if word.strip())
        self.max_page_bytes = max_page_bytes or MAX_PAGE_BYTES
        if self.max_page_bytes < 1:
            raise ValueError("maximum page size must be positive")
        self._sleep = sleeper or time.sleep
        self._random = random_source or random.random
        self._last_request = {}
        self._cooldown_until = {}
        self._refusals = {}
        self._robots_cache = {}

    @staticmethod
    def _parse_duration(value, setting: str) -> float:
        if isinstance(value, (int, float)):
            seconds = float(value)
        else:
            raw = str(value).strip().lower()
            multiplier = 1.0
            if raw.endswith("ms"):
                multiplier, raw = 0.001, raw[:-2]
            elif raw.endswith("s"):
                raw = raw[:-1]
            elif raw.endswith("m"):
                multiplier, raw = 60.0, raw[:-1]
            try:
                seconds = float(raw) * multiplier
            except ValueError as exc:
                raise ValueError(f"{setting} must be a duration in seconds") from exc
        if seconds < 0:
            raise ValueError(f"{setting} cannot be negative")
        return seconds

    @staticmethod
    def _normalize_host(host: str) -> str:
        normalized = host.strip().lower().rstrip(".")
        if normalized.startswith("www."):
            normalized = normalized[4:]
        return normalized

    def _allowed_host(self, host: str) -> bool:
        return self._normalize_host(host) in self.allowed_hosts

    @staticmethod
    def _validated_http_url(raw_url: str) -> Optional[Tuple[str, str, str]]:
        try:
            parsed = urlsplit(raw_url)
        except ValueError:
            return None
        if parsed.scheme.lower() not in ("http", "https") or not parsed.hostname or parsed.username or parsed.password:
            return None
        origin = f"{parsed.scheme.lower()}://{parsed.netloc}"
        return origin, parsed.hostname, parsed.path or "/"

    def _max_urls(self, requested: Optional[int]) -> int:
        if requested is None:
            value = os.environ.get("CRAWL_MAX_URLS", str(DEFAULT_MAX_URLS))
            try:
                requested = int(value)
            except ValueError as exc:
                raise ValueError("CRAWL_MAX_URLS must be an integer from 1 to 5000") from exc
        if requested < 1 or requested > MAX_DISCOVERED_URLS:
            raise ValueError("maximum discovered URLs must be from 1 to 5000")
        return requested

    def _request(self, client, raw_url: str, max_bytes: int, accept: Optional[str] = None):
        validated = self._validated_http_url(raw_url)
        if validated is None:
            raise ValueError(f"not an HTTP(S) URL: {raw_url}")
        _origin, host, _path = validated
        if not self._allowed_host(host):
            raise ValueError(f"host {host} is not on the allowed list")
        parsed = urlsplit(raw_url)
        request_host = parsed.netloc.lower()
        if self._refusals.get(request_host, 0) >= 2:
            raise RuntimeError("site has refused us twice (403/429); stopped asking it")

        now = time.monotonic()
        wait_seconds = 0.0
        previous = self._last_request.get(request_host)
        if previous is not None:
            wait_seconds = max(0.0, previous + self.delay + self._random() * self.jitter - now)
        cooldown = self._cooldown_until.get(request_host, 0.0)
        wait_seconds = max(wait_seconds, cooldown - time.time())
        if wait_seconds > 0:
            self._sleep(wait_seconds)

        headers = {
            "User-Agent": f"{CRAWLER_NAME} (+{self.contact})",
            "Accept": accept or "text/plain,application/xml,text/xml,*/*;q=0.1",
        }
        try:
            with client.stream("GET", raw_url, headers=headers) as response:
                status = response.status_code
                response_headers = dict(response.headers)
                self._note_response(request_host, status, response_headers)
                if status != 200:
                    return status, response_headers, b"", False
                content_length = response.headers.get("Content-Length")
                if content_length:
                    try:
                        if int(content_length) > max_bytes:
                            return status, response_headers, b"", True
                    except ValueError:
                        pass
                body = bytearray()
                too_large = False
                for chunk in response.iter_bytes():
                    if len(body) + len(chunk) > max_bytes:
                        body.extend(chunk[: max_bytes + 1 - len(body)])
                        too_large = True
                        break
                    body.extend(chunk)
                return status, response_headers, bytes(body), too_large
        finally:
            self._last_request[request_host] = time.monotonic()

    def _note_response(self, host: str, status: int, headers: Dict[str, str]) -> None:
        normalized_headers = {key.lower(): value for key, value in headers.items()}
        if status in (429, 503):
            retry_after = normalized_headers.get("retry-after", "")
            try:
                cooldown = float(retry_after)
            except ValueError:
                try:
                    retry_at = parsedate_to_datetime(retry_after)
                    if retry_at.tzinfo is None:
                        retry_at = retry_at.replace(tzinfo=timezone.utc)
                    cooldown = max(0.0, retry_at.timestamp() - time.time())
                except (TypeError, ValueError, OverflowError):
                    cooldown = 60.0
            self._cooldown_until[host] = time.time() + min(MAX_RETRY_AFTER_SECONDS, max(0.0, cooldown))
        if status in (403, 429):
            self._refusals[host] = self._refusals.get(host, 0) + 1
        elif status == 200:
            self._refusals[host] = 0

    def _robots_for(self, client, origin: str):
        if origin in self._robots_cache:
            return self._robots_cache[origin]
        status, _headers, body, too_large = self._request(
            client,
            urljoin(origin + "/", "robots.txt"),
            MAX_ROBOTS_BYTES,
        )
        if status in (404, 410):
            rules, hints = _RobotsRules(), []
        elif status != 200 or too_large:
            rules, hints = _RobotsRules(disallow=("/",)), []
        else:
            content = body.decode("utf-8-sig", errors="replace")
            rules = _parse_robots(content)
            hints = _sitemap_hints(content, origin)
        self._robots_cache[origin] = rules, hints
        return rules, hints

    @staticmethod
    def _parse_sitemap(body: bytes):
        try:
            root = ET.fromstring(body)
        except ET.ParseError as exc:
            raise ValueError(f"invalid sitemap XML: {exc}") from exc

        def local_name(tag: str) -> str:
            return tag.rsplit("}", 1)[-1].split(":")[-1].lower()

        def child_location(element) -> str:
            for child in element:
                if local_name(child.tag) == "loc" and child.text:
                    return child.text.strip()
            return ""

        sitemap_urls, page_urls = [], []
        root_name = local_name(root.tag)
        if root_name == "sitemapindex":
            sitemap_urls = [child_location(child) for child in root if local_name(child.tag) == "sitemap"]
        elif root_name == "urlset":
            page_urls = [child_location(child) for child in root if local_name(child.tag) == "url"]
        return [url for url in sitemap_urls if url], [url for url in page_urls if url]

    @staticmethod
    def _decompress_sitemap(body: bytes, raw_url: str, headers: Dict[str, str]) -> bytes:
        parsed = urlsplit(raw_url)
        normalized_headers = {key.lower(): value.lower() for key, value in headers.items()}
        content_type = normalized_headers.get("content-type", "")
        content_encoding = normalized_headers.get("content-encoding", "")
        is_gzip_file = parsed.path.lower().endswith(".gz") or "gzip" in content_type
        if not is_gzip_file or content_encoding == "gzip":
            return body
        try:
            decompressor = zlib.decompressobj(16 + zlib.MAX_WBITS)
            expanded = decompressor.decompress(body, MAX_SITEMAP_BYTES + 1)
            if len(expanded) > MAX_SITEMAP_BYTES or decompressor.unconsumed_tail:
                raise ValueError("decompressed sitemap exceeds the size limit")
            expanded += decompressor.flush(MAX_SITEMAP_BYTES + 1 - len(expanded))
        except (zlib.error, ValueError) as exc:
            raise ValueError(f"invalid or oversized gzip sitemap: {exc}") from exc
        if len(expanded) > MAX_SITEMAP_BYTES:
            raise ValueError("decompressed sitemap exceeds the size limit")
        return expanded

    @staticmethod
    def _excluded_path(raw_url: str) -> bool:
        path = unquote(urlsplit(raw_url).path).lower()
        path_parts = {
            re.sub(r"\.(?:html?|php|aspx?|xml)$", "", segment)
            for segment in path.split("/")
        }
        return any(word in path_parts for word in SKIP_PATH_WORDS)

    def discover_urls(self, site: str, max_urls: Optional[int] = None) -> List[str]:
        """List allowed sitemap URLs for human review; never fetch page content."""
        if not self.contact:
            raise ValueError("CRAWL_CONTACT is required so site owners can identify and contact the crawler")
        limit = self._max_urls(max_urls)
        site_url = self._validated_http_url(site)
        if site_url is None:
            raise ValueError(f"{site!r} is not an HTTP(S) site address")
        origin, host, _path = site_url
        if not self._allowed_host(host):
            raise ValueError(f"host {host} is not on the allowed list")
        try:
            import httpx
        except ImportError as exc:
            raise ImportError("httpx is required for sitemap discovery: pip install httpx") from exc

        urls = []
        seen_urls = set()
        seen_sitemaps = set()
        sitemap_count = 0

        with httpx.Client(timeout=self.timeout, follow_redirects=False) as client:
            _site_rules, hints = self._robots_for(client, origin)
            sitemap_roots = hints or [urljoin(origin + "/", "sitemap.xml")]

            def walk_sitemap(raw_sitemap_url: str, depth: int) -> None:
                nonlocal sitemap_count
                if depth > MAX_SITEMAP_DEPTH or sitemap_count >= MAX_SITEMAP_FILES or len(urls) >= limit:
                    return
                sitemap_url = urljoin(origin + "/", raw_sitemap_url)
                if sitemap_url in seen_sitemaps:
                    return
                seen_sitemaps.add(sitemap_url)
                sitemap_address = self._validated_http_url(sitemap_url)
                if sitemap_address is None:
                    logger.warning("Ignoring invalid sitemap URL %s", sitemap_url)
                    return
                sitemap_origin, sitemap_host, sitemap_path = sitemap_address
                if not self._allowed_host(sitemap_host):
                    logger.warning("Ignoring sitemap on a non-allowlisted host: %s", sitemap_url)
                    return
                request_host = urlsplit(sitemap_url).netloc.lower()
                if self._refusals.get(request_host, 0) >= 2:
                    logger.warning("Stopping sitemap requests to refusing host %s", sitemap_host)
                    return
                sitemap_rules, _host_hints = self._robots_for(client, sitemap_origin)
                if not sitemap_rules.allows(sitemap_path):
                    logger.info("Skipping sitemap disallowed by robots.txt: %s", sitemap_url)
                    return
                sitemap_count += 1
                try:
                    status, headers, body, too_large = self._request(client, sitemap_url, MAX_SITEMAP_BYTES)
                except RuntimeError as exc:
                    logger.warning("Stopping sitemap requests: %s", exc)
                    return
                if status != 200:
                    logger.warning("Sitemap %s returned HTTP %d", sitemap_url, status)
                    return
                if too_large:
                    logger.warning("Sitemap %s exceeds the %d-byte limit", sitemap_url, MAX_SITEMAP_BYTES)
                    return
                try:
                    body = self._decompress_sitemap(body, sitemap_url, headers)
                    nested_sitemaps, page_urls = self._parse_sitemap(body)
                except ValueError as exc:
                    logger.warning("Skipping sitemap %s: %s", sitemap_url, exc)
                    return

                for nested_url in nested_sitemaps:
                    if len(urls) >= limit or sitemap_count >= MAX_SITEMAP_FILES:
                        break
                    walk_sitemap(urljoin(sitemap_url, nested_url), depth + 1)
                for page_url in page_urls:
                    if len(urls) >= limit:
                        break
                    absolute_url = urljoin(sitemap_url, page_url)
                    if absolute_url in seen_urls:
                        continue
                    page_address = self._validated_http_url(absolute_url)
                    if page_address is None:
                        continue
                    page_origin, page_host, page_path = page_address
                    if not self._allowed_host(page_host) or self._excluded_path(absolute_url):
                        continue
                    page_rules, _page_hints = self._robots_for(client, page_origin)
                    if not page_rules.allows(page_path):
                        continue
                    seen_urls.add(absolute_url)
                    urls.append(absolute_url)

            for sitemap_url in sitemap_roots:
                if len(urls) >= limit or sitemap_count >= MAX_SITEMAP_FILES:
                    break
                walk_sitemap(sitemap_url, 0)

        return urls

    @staticmethod
    def _raw_filename(url: str) -> str:
        parsed = urlsplit(url)
        host = parsed.hostname or "url"
        raw_slug = unicodedata.normalize("NFKD", f"{host}-{parsed.path.strip('/')}")
        ascii_slug = raw_slug.encode("ascii", errors="ignore").decode("ascii").lower()
        slug = re.sub(r"[^a-z0-9]+", "-", ascii_slug).strip("-")
        if not slug:
            slug = hashlib.sha256(url.encode("utf-8")).hexdigest()[:16]
        slug = slug[: 90 - len(".raw")].rstrip("-")
        return f"{slug or 'page'}.raw"

    @staticmethod
    def _collapse(text: str) -> str:
        return re.sub(r"\s+", " ", text).strip()

    @staticmethod
    def _render_markdown(root) -> str:
        from bs4 import NavigableString, Tag

        dropped = {
            "script", "style", "noscript", "nav", "header", "footer", "aside", "form", "svg", "iframe",
        }

        def render(node, depth: int = 0) -> str:
            if isinstance(node, NavigableString):
                return re.sub(r"\s+", " ", str(node))
            if not isinstance(node, Tag):
                return ""
            name = node.name.lower()
            if name in dropped:
                return ""
            if name in ("ul", "ol"):
                items = []
                for index, item in enumerate(node.find_all("li", recursive=False), start=1):
                    inline_parts, nested_lists = [], []
                    for child in item.children:
                        if isinstance(child, Tag) and child.name.lower() in ("ul", "ol"):
                            nested_lists.append(render(child, depth + 1).strip())
                        else:
                            inline_parts.append(render(child, depth))
                    text = WebCollector._collapse(" ".join(inline_parts))
                    marker = f"{index}. " if name == "ol" else "- "
                    line = f"{'  ' * depth}{marker}{text}"
                    if nested_lists:
                        line += "\n" + "\n".join(part for part in nested_lists if part)
                    items.append(line)
                return "\n\n" + "\n".join(items) + "\n\n"
            if re.fullmatch(r"h[1-6]", name):
                level = int(name[1])
                text = WebCollector._collapse(" ".join(render(child, depth) for child in node.children))
                return f"\n\n{'#' * level} {text}\n\n" if text else ""
            if name == "table":
                rows = []
                for row in node.find_all("tr"):
                    cells = [
                        WebCollector._collapse(" ".join(render(child, depth) for child in cell.children))
                        for cell in row.find_all(("th", "td"), recursive=False)
                    ]
                    if cells:
                        rows.append(cells)
                if not rows:
                    return ""
                markdown_rows = ["| " + " | ".join(row) + " |" for row in rows]
                if node.find("th"):
                    markdown_rows.insert(1, "| " + " | ".join("---" for _ in rows[0]) + " |")
                return "\n\n" + "\n".join(markdown_rows) + "\n\n"
            if name == "br":
                return "\n"
            if name == "hr":
                return "\n\n---\n\n"
            if name == "img":
                return node.get("alt", "")

            content = "".join(render(child, depth) for child in node.children)
            if name in ("strong", "b"):
                return f"**{content.strip()}**"
            if name in ("em", "i"):
                return f"*{content.strip()}*"
            if name == "code":
                return f"`{content.strip()}`"
            if name == "a":
                label = content.strip()
                href = node.get("href", "").strip()
                return f"[{label}]({href})" if href and label else label
            if name in ("p", "div", "section", "article", "main", "blockquote", "figure", "figcaption"):
                return f"\n\n{content}\n\n"
            return content

        markdown = render(root)
        markdown = re.sub(r"[ \t]+\n", "\n", markdown)
        markdown = re.sub(r"\n[ \t]+", "\n", markdown)
        markdown = re.sub(r"\n{3,}", "\n\n", markdown)
        return markdown.strip()

    @staticmethod
    def _extract_title(soup, url: str) -> str:
        title = soup.title.get_text(" ", strip=True) if soup.title else ""
        if not title:
            heading = soup.find("h1")
            title = heading.get_text(" ", strip=True) if heading else ""
        title = re.sub(r"\s+", " ", title).strip()
        if " | " in title:
            title = title.rsplit(" | ", 1)[0].strip()
        elif " - " in title:
            title_prefix, suffix = title.rsplit(" - ", 1)
            if len(suffix) < 50 and not re.search(r"[.,;]", suffix):
                title = title_prefix.strip()
        return title or url

    @staticmethod
    def _language(soup, host: str) -> str:
        html_element = soup.find("html")
        html_language = html_element.get("lang", "").split("-", 1)[0].lower() if html_element else ""
        if html_language in ("vi", "en"):
            return html_language
        normalized_host = WebCollector._normalize_host(host)
        if normalized_host in VIETNAMESE_HOSTS or normalized_host.endswith(".vn"):
            return "vi"
        if any(
            normalized_host == english_host or normalized_host.endswith("." + english_host)
            for english_host in ENGLISH_HOSTS
        ):
            return "en"
        return "unknown"

    def _news_reason(self, url: str, title: str) -> str:
        if self._excluded_path(url):
            return "address path matches the non-medical filter"
        title_text = " ".join(title.lower().split())
        for word in (*SKIP_TITLE_WORDS, *self.skip_words):
            phrase = " ".join(word.lower().split())
            if phrase and re.search(rf"(?<!\w){re.escape(phrase)}(?!\w)", title_text):
                return f'title contains "{phrase}"'
        return ""

    def _fetch_document(self, client, url: str) -> Document:
        if not self.contact:
            raise ValueError("CRAWL_CONTACT is required so site owners can identify and contact the crawler")
        address = self._validated_http_url(url)
        if address is None:
            raise ValueError(f"{url!r} is not an HTTP(S) URL")
        origin, host, path = address
        if not self._allowed_host(host):
            raise ValueError(f"host {host} is not on the allowed list")
        request_host = urlsplit(url).netloc.lower()
        if self._refusals.get(request_host, 0) >= 2:
            raise RuntimeError("site has refused us twice (403/429); stopped asking it")
        robots, _hints = self._robots_for(client, origin)
        if not robots.allows(path):
            raise ValueError("disallowed by robots.txt")

        status, _headers, body, too_large = self._request(
            client,
            url,
            self.max_page_bytes,
            accept="text/html,text/plain",
        )
        if status != 200:
            raise ValueError(f"HTTP {status}")
        if too_large:
            raise ValueError(f"page exceeds the {self.max_page_bytes}-byte limit")

        try:
            from bs4 import BeautifulSoup
        except ImportError as exc:
            raise ImportError("beautifulsoup4 is required for web crawling: pip install beautifulsoup4") from exc
        soup = BeautifulSoup(body, "html.parser")
        title = self._extract_title(soup, url)
        for element in soup((
            "script", "style", "noscript", "nav", "header", "footer", "aside", "form", "svg", "iframe",
        )):
            element.decompose()
        article = soup.find("article") or soup.find("main") or soup.body or soup
        content = self._render_markdown(article)
        reason = self._news_reason(url, title)
        if reason:
            raise ValueError(f"skipped, looks like hospital or community news, not medical content ({reason})")
        if len(content) < 200:
            raise ValueError("no readable text found")

        retrieved = datetime.now(timezone.utc)
        filename = self._raw_filename(url)
        return Document(
            id=f"web_{filename[:-4]}",
            title=title,
            source=url,
            doc_type=DocType.EDUCATION,
            permission_status=PermissionStatus.PENDING,
            language=self._language(soup, host),
            content=content,
            metadata={"url": url, "retrieved_at": retrieved.isoformat()},
        )

    def crawl_url(self, url: str) -> Optional[Document]:
        """Fetch one explicitly selected URL and extract review-only Markdown."""
        if not self.contact:
            logger.error("CRAWL_CONTACT is required so site owners can identify and contact the crawler")
            return None
        try:
            import httpx
        except ImportError as exc:
            raise ImportError("httpx is required for web crawling: pip install httpx") from exc
        try:
            with httpx.Client(timeout=self.timeout, follow_redirects=False) as client:
                return self._fetch_document(client, url)
        except Exception as exc:
            logger.warning("Exception crawling %s: %s", url, exc)
            return None

    def save_raw(self, doc: Document, out_dir: Path, filename: Optional[str] = None) -> Path:
        """Write the quarantined Markdown .raw contract without corpus metadata."""
        out_dir.mkdir(parents=True, exist_ok=True)
        raw_file = out_dir / (filename or self._raw_filename(doc.source))
        if raw_file.exists():
            logger.info("already saved, skipping %s", raw_file.name)
            return raw_file
        retrieved_at = doc.metadata.get("retrieved_at", "")
        if isinstance(retrieved_at, datetime):
            retrieved = retrieved_at.astimezone(timezone.utc).date().isoformat()
        else:
            retrieved = str(retrieved_at).split("T", 1)[0] or datetime.now(timezone.utc).date().isoformat()
        translation_metadata = "".join(
            f"{key}: {json.dumps(str(doc.metadata[key]), ensure_ascii=False)}\n"
            for key in (
                "translation_of",
                "translation_provider",
                "translation_model",
                "translation_source_checksum",
            )
            if doc.metadata.get(key)
        )
        front_matter = (
            "---\n"
            f"source: {json.dumps(doc.source, ensure_ascii=False)}\n"
            f"title: {json.dumps(doc.title, ensure_ascii=False)}\n"
            f"retrieved: {retrieved}\n"
            f"language: {doc.language}\n"
            f"notice: {json.dumps(RAW_NOTICE, ensure_ascii=False)}\n"
            f"{translation_metadata}"
            "---\n\n"
        )
        with raw_file.open("x", encoding="utf-8", newline="\n") as raw_handle:
            raw_handle.write(front_matter)
            raw_handle.write(doc.content.rstrip() + "\n")
        os.chmod(raw_file, 0o644)
        return raw_file

    def crawl_list(self, urls: List[str], out_dir: Path) -> List[Path]:
        if not self.contact:
            raise ValueError("CRAWL_CONTACT is required so site owners can identify and contact the crawler")
        try:
            import httpx
        except ImportError as exc:
            raise ImportError("httpx is required for web crawling: pip install httpx") from exc

        out_dir.mkdir(parents=True, exist_ok=True)
        saved_paths = []
        with httpx.Client(timeout=self.timeout, follow_redirects=False) as client:
            for url in urls:
                raw_file = out_dir / self._raw_filename(url)
                if raw_file.exists():
                    logger.info("already saved, skipping %s", raw_file.name)
                    continue
                try:
                    doc = self._fetch_document(client, url)
                    saved_paths.append(self.save_raw(doc, out_dir))
                except Exception as exc:
                    logger.warning("Skipped %s: %s", url, exc)
        return saved_paths
