"""Lightweight async web page content extractor."""

from __future__ import annotations

import re
import httpx
from bs4 import BeautifulSoup

DEFAULT_HEADERS = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    ),
    "Accept-Language": "en-US,en;q=0.9,ru;q=0.8,ja;q=0.7,zh-CN;q=0.6",
}


async def fetch_page_excerpt(client: httpx.AsyncClient, url: str, max_chars: int = 420) -> str:
    """Fetch a webpage and extract a clean readable text excerpt."""
    try:
        resp = await client.get(
            url,
            headers=DEFAULT_HEADERS,
            follow_redirects=True,
            timeout=4.5,
        )
        if resp.status_code >= 400:
            return ""
        ctype = resp.headers.get("content-type", "").lower()
        if "text/html" not in ctype and "application/xhtml" not in ctype:
            return ""

        html = resp.text[:220_000]
        soup = BeautifulSoup(html, "html.parser")

        for tag in soup(["script", "style", "noscript", "header", "footer", "nav", "aside", "svg", "form"]):
            tag.decompose()

        # Prefer <article> or <main> if present
        root = soup.find("article") or soup.find("main") or soup.body or soup
        paragraphs = []
        for el in root.find_all(["p", "li"], limit=24):
            txt = re.sub(r"\s+", " ", el.get_text(" ", strip=True)).strip()
            if len(txt) >= 45:
                paragraphs.append(txt)
            if sum(len(p) for p in paragraphs) >= max_chars * 1.4:
                break

        joined = " ".join(paragraphs).strip()
        if not joined:
            meta_desc = soup.find("meta", attrs={"name": "description"}) or soup.find(
                "meta", attrs={"property": "og:description"}
            )
            if meta_desc and meta_desc.get("content"):
                joined = re.sub(r"\s+", " ", str(meta_desc["content"])).strip()

        if len(joined) > max_chars:
            joined = joined[: max_chars - 1].rsplit(" ", 1)[0] + "…"
        return joined
    except Exception:
        return ""
