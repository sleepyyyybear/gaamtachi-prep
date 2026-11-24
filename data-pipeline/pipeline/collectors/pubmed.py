from __future__ import annotations

import hashlib
import json
import logging
import time
from pathlib import Path
from typing import Any, Dict, List, Optional
import xml.etree.ElementTree as ET

from ..models import DocType, Document, PermissionStatus

logger = logging.getLogger(__name__)

NCBI_ESEARCH_URL = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/esearch.fcgi"
NCBI_EFETCH_URL = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi"


class PubMedCollector:
    """PubMed E-utilities client with disk caching for research articles."""

    def __init__(
        self,
        cache_dir: Optional[Path] = None,
        ttl_seconds: int = 86400 * 7,  # 7-day default cache
        api_key: Optional[str] = None,
        email: str = "pipeline@gamatachi.org",
        tool: str = "GaamtachiDataPipeline",
    ):
        self.cache_dir = cache_dir or Path(".cache/pubmed")
        self.cache_dir.mkdir(parents=True, exist_ok=True)
        self.ttl_seconds = ttl_seconds
        self.api_key = api_key
        self.email = email
        self.tool = tool

    def _cache_path(self, key: str) -> Path:
        h = hashlib.sha256(key.encode("utf-8")).hexdigest()
        return self.cache_dir / f"{h}.json"

    def _get_cache(self, key: str) -> Optional[Any]:
        p = self._cache_path(key)
        if not p.exists():
            return None
        try:
            data = json.loads(p.read_text(encoding="utf-8"))
            if time.time() - data.get("timestamp", 0) < self.ttl_seconds:
                return data.get("payload")
        except Exception:
            return None
        return None

    def _set_cache(self, key: str, payload: Any) -> None:
        p = self._cache_path(key)
        data = {
            "timestamp": time.time(),
            "payload": payload,
        }
        p.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")

    def search(self, term: str, retmax: int = 20) -> List[str]:
        """Searches PubMed for PMIDs matching query term."""
        cache_key = f"esearch:{term}:{retmax}"
        cached = self._get_cache(cache_key)
        if cached is not None:
            return cached

        params = {
            "db": "pubmed",
            "term": term,
            "retmode": "json",
            "retmax": str(retmax),
            "tool": self.tool,
            "email": self.email,
        }
        if self.api_key:
            params["api_key"] = self.api_key

        try:
            import httpx
        except ImportError:
            raise ImportError("httpx is required for PubMed querying: pip install httpx")

        with httpx.Client(timeout=20.0) as client:
            resp = client.get(NCBI_ESEARCH_URL, params=params)
            resp.raise_for_status()
            data = resp.json()
            id_list = data.get("esearchresult", {}).get("idlist", [])
            self._set_cache(cache_key, id_list)
            return id_list

    def fetch_details(self, pmids: List[str]) -> List[Document]:
        """Fetches XML records for PMIDs and parses title, abstract, and metadata."""
        if not pmids:
            return []

        cache_key = f"efetch:{','.join(sorted(pmids))}"
        cached = self._get_cache(cache_key)
        if cached is not None:
            return [Document(**d) for d in cached]

        params = {
            "db": "pubmed",
            "id": ",".join(pmids),
            "retmode": "xml",
            "tool": self.tool,
            "email": self.email,
        }
        if self.api_key:
            params["api_key"] = self.api_key

        with httpx.Client(timeout=30.0) as client:
            resp = client.get(NCBI_EFETCH_URL, params=params)
            resp.raise_for_status()

        root = ET.fromstring(resp.text)
        documents = []

        for article in root.findall(".//PubmedArticle"):
            pmid_elem = article.find(".//MedlineCitation/PMID")
            pmid = pmid_elem.text.strip() if pmid_elem is not None and pmid_elem.text else ""
            if not pmid:
                continue

            title_elem = article.find(".//ArticleTitle")
            title = title_elem.text.strip() if title_elem is not None and title_elem.text else f"PubMed {pmid}"

            abstract_texts = article.findall(".//Abstract/AbstractText")
            abstract = "\n\n".join(
                a.text.strip() for a in abstract_texts if a.text
            ).strip()

            journal_elem = article.find(".//Journal/Title")
            journal = journal_elem.text.strip() if journal_elem is not None and journal_elem.text else "PubMed"

            doc = Document(
                id=f"pmid_{pmid}",
                title=title,
                source=f"https://pubmed.ncbi.nlm.nih.gov/{pmid}/",
                doc_type=DocType.RESEARCH,
                license="PubMed Public Metadata / Open Access",
                permission_status=PermissionStatus.CLEARED,
                language="en",
                content=f"# {title}\n\n**Journal:** {journal}\n**PMID:** {pmid}\n\n## Abstract\n\n{abstract}",
                metadata={"pmid": pmid, "journal": journal},
            )
            documents.append(doc)

        self._set_cache(cache_key, [d.model_dump() for d in documents])
        return documents
