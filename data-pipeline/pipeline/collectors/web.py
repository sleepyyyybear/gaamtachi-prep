from __future__ import annotations

import hashlib
import json
import logging
import re
import time
from pathlib import Path
from typing import Dict, List, Optional
from urllib.parse import urljoin, urlparse

from ..models import DocType, Document, PermissionStatus

logger = logging.getLogger(__name__)


class WebCollector:
    """Polite web crawler that extracts health content into raw isolated files."""

    def __init__(
        self,
        delay_seconds: float = 1.0,
        user_agent: str = "GaamtachiHealthBot/1.0 (+https://gamatachi.org/bot)",
        timeout: float = 15.0,
    ):
        self.delay = delay_seconds
        self.user_agent = user_agent
        self.timeout = timeout

    def crawl_url(self, url: str) -> Optional[Document]:
        """Fetches a single URL and extracts basic metadata and raw content."""
        headers = {"User-Agent": self.user_agent}
        try:
            import httpx
            from bs4 import BeautifulSoup
        except ImportError:
            raise ImportError("httpx and beautifulsoup4 are required for web crawling: pip install httpx beautifulsoup4")

        try:
            with httpx.Client(timeout=self.timeout, follow_redirects=True) as client:
                resp = client.get(url, headers=headers)
                if resp.status_code != 200:
                    logger.warning("Failed to fetch %s: status %d", url, resp.status_code)
                    return None

                soup = BeautifulSoup(resp.text, "html.parser")

                # Remove scripts, styles, forms, and navigation
                for element in soup(["script", "style", "nav", "footer", "header", "form"]):
                    element.decompose()

                title = ""
                if soup.title and soup.title.string:
                    title = soup.title.string.strip()
                elif soup.find("h1"):
                    title = soup.find("h1").get_text().strip()
                else:
                    title = url

                # Generate clean ID
                url_slug = re.sub(r"[^a-zA-Z0-9_-]", "_", urlparse(url).path.strip("/"))
                if not url_slug:
                    url_slug = hashlib.md5(url.encode()).hexdigest()[:12]
                doc_id = f"web_{url_slug}"

                # Extract main body text or article
                article = soup.find("article") or soup.find("main") or soup.body
                content = article.get_text(separator="\n\n").strip() if article else ""

                return Document(
                    id=doc_id,
                    title=title,
                    source=url,
                    doc_type=DocType.EDUCATION,
                    license="Web Crawl (Fair Use / Public Health)",
                    permission_status=PermissionStatus.PENDING,
                    language="vi" if any(c in resp.text for c in "àáảãạăắằẳẵặâấầẩẫậ") else "en",
                    content=content,
                    metadata={"url": url, "status_code": resp.status_code},
                )
        except Exception as e:
            logger.error("Exception crawling %s: %s", url, e)
            return None

    def save_raw(self, doc: Document, out_dir: Path) -> Path:
        """Saves a crawled document to an isolated .raw file to prevent premature ingestion."""
        out_dir.mkdir(parents=True, exist_ok=True)
        raw_file = out_dir / f"{doc.id}.raw"
        payload = {
            "NOTICE": "RAW_CRAWLED_DATA - DO NOT INGEST INTO ADVISOR OR RETRIEVAL WITHOUT TRIAGE",
            "id": doc.id,
            "title": doc.title,
            "source": doc.source,
            "doc_type": doc.doc_type.value,
            "language": doc.language,
            "permission_status": doc.permission_status.value,
            "content": doc.content,
            "metadata": doc.metadata,
        }
        raw_file.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")
        return raw_file

    def crawl_list(self, urls: List[str], out_dir: Path) -> List[Path]:
        saved_paths = []
        for url in urls:
            doc = self.crawl_url(url)
            if doc:
                p = self.save_raw(doc, out_dir)
                saved_paths.append(p)
            time.sleep(self.delay)
        return saved_paths
