"""Multilingual web, tech blog, paper, and knowledge search connectors."""

from __future__ import annotations

import asyncio
import hashlib
import re
import urllib.parse
import xml.etree.ElementTree as ET
import httpx
from bs4 import BeautifulSoup

from ..config import RuntimeConfig
from ..models import RawCandidate

DDG_REGIONS = {
    "EN": "us-en",
    "RU": "ru-ru",
    "JA": "jp-ja",
    "ZH": "cn-zh",
    "DE": "de-de",
    "KO": "kr-kr",
}

WIKI_SUBDOMAINS = {
    "EN": "en",
    "RU": "ru",
    "JA": "ja",
    "ZH": "zh",
    "DE": "de",
    "KO": "ko",
}


def _domain_of(url: str) -> str:
    try:
        host = urllib.parse.urlparse(url).netloc.lower()
        return host.removeprefix("www.") or "web"
    except Exception:
        return "web"


async def search_web_multilingual(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 6,
) -> list[RawCandidate]:
    """Run multilingual article/web search across available open engines in parallel."""
    tasks: list = []

    if cfg.searxng_url:
        for lang, q in list(expanded_queries.items())[:4]:
            tasks.append(_search_searxng(client, cfg.searxng_url, lang, q, per_lang=2))
    elif cfg.tavily_api_key:
        for lang, q in list(expanded_queries.items())[:3]:
            tasks.append(_search_tavily(client, cfg.tavily_api_key, lang, q, per_lang=2))
    else:
        # Zero-key multilingual stack: DuckDuckGo + Qiita (JA) + HN Algolia (EN) + arXiv + Wikipedia
        for lang, q in list(expanded_queries.items())[:4]:
            tasks.append(_search_ddg_html(client, lang, q, per_lang=2))

        if "JA" in expanded_queries:
            tasks.append(_search_qiita(client, expanded_queries["JA"], limit=2))
        if "EN" in expanded_queries:
            tasks.append(_search_hn_algolia(client, expanded_queries["EN"], limit=2))
            tasks.append(_search_arxiv(client, expanded_queries["EN"], limit=2))
        for lang in ("ZH", "DE", "KO", "RU"):
            if lang in expanded_queries:
                tasks.append(_search_wikipedia(client, lang, expanded_queries[lang], limit=1))

    batches = await asyncio.gather(*tasks, return_exceptions=True)

    # Interleave across languages so the results are truly multilingual
    by_lang: dict[str, list[RawCandidate]] = {}
    seen_urls: set[str] = set()
    for batch in batches:
        if not isinstance(batch, list):
            continue
        for cand in batch:
            norm_url = cand.url.rstrip("/")
            if norm_url in seen_urls:
                continue
            # Skip github/youtube here since dedicated connectors handle them better
            dom = _domain_of(cand.url)
            if "github.com" in dom or "youtube.com" in dom or "youtu.be" in dom:
                continue
            seen_urls.add(norm_url)
            by_lang.setdefault(cand.lang, []).append(cand)

    merged: list[RawCandidate] = []
    lang_keys = list(by_lang.keys())
    idx = 0
    while len(merged) < limit and lang_keys:
        progressed = False
        for k in list(lang_keys):
            bucket = by_lang[k]
            if idx < len(bucket):
                merged.append(bucket[idx])
                progressed = True
                if len(merged) >= limit:
                    break
        if not progressed:
            break
        idx += 1

    return merged


async def _search_searxng(
    client: httpx.AsyncClient,
    base_url: str,
    lang: str,
    query: str,
    per_lang: int = 2,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            f"{base_url}/search",
            params={"q": query, "format": "json", "language": lang.lower(), "safesearch": 2},
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json().get("results", [])[:per_lang]:
            url = item.get("url")
            title = (item.get("title") or "").strip()
            if not url or not title:
                continue
            out.append(
                RawCandidate(
                    id="sx-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang=lang,
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=(item.get("content") or "").strip(),
                    meta=f"SearXNG · {lang}",
                    extra={"tags": ["SearXNG", lang]},
                )
            )
    except Exception:
        pass
    return out


async def _search_tavily(
    client: httpx.AsyncClient,
    api_key: str,
    lang: str,
    query: str,
    per_lang: int = 2,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.post(
            "https://api.tavily.com/search",
            json={"api_key": api_key, "query": query, "max_results": per_lang},
            timeout=7.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json().get("results", [])[:per_lang]:
            url = item.get("url")
            title = (item.get("title") or "").strip()
            if not url or not title:
                continue
            out.append(
                RawCandidate(
                    id="tv-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang=lang,
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=(item.get("content") or "").strip()[:360],
                    meta=f"Tavily · {lang}",
                    extra={"tags": ["Tavily", lang]},
                )
            )
    except Exception:
        pass
    return out


async def _search_ddg_html(
    client: httpx.AsyncClient,
    lang: str,
    query: str,
    per_lang: int = 2,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.post(
            "https://html.duckduckgo.com/html/",
            data={"q": query, "kl": DDG_REGIONS.get(lang, "us-en"), "kp": "1"},
            headers={
                "User-Agent": (
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
                ),
            },
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        soup = BeautifulSoup(resp.text, "html.parser")
        for res in soup.select(".result")[: per_lang + 2]:
            link = res.select_one("a.result__a")
            if not link:
                continue
            href = str(link.get("href") or "")
            url = _unwrap_ddg_url(href)
            if not url.startswith("http"):
                continue
            title = link.get_text(" ", strip=True)
            snip_el = res.select_one(".result__snippet")
            snippet = snip_el.get_text(" ", strip=True) if snip_el else ""
            out.append(
                RawCandidate(
                    id="ddg-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang=lang,
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=snippet,
                    meta=f"Web · {lang}",
                    extra={"tags": [_domain_of(url), lang]},
                )
            )
            if len(out) >= per_lang:
                break
    except Exception:
        pass
    return out


def _unwrap_ddg_url(href: str) -> str:
    if "uddg=" in href:
        parsed = urllib.parse.urlparse(href)
        qs = urllib.parse.parse_qs(parsed.query)
        if "uddg" in qs and qs["uddg"]:
            return qs["uddg"][0]
    if href.startswith("//"):
        return "https:" + href
    return href


async def _search_qiita(client: httpx.AsyncClient, query: str, limit: int = 2) -> list[RawCandidate]:
    """Public Japanese engineering articles via Qiita API v2."""
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://qiita.com/api/v2/items",
            params={"query": query, "per_page": limit},
            timeout=5.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json()[:limit]:
            url = item.get("url")
            title = (item.get("title") or "").strip()
            if not url or not title:
                continue
            body = re.sub(r"[#*`\n\r]+", " ", (item.get("body") or ""))
            body = re.sub(r"\s+", " ", body).strip()[:320]
            likes = item.get("likes_count", 0)
            tags = [t.get("name", "") for t in (item.get("tags") or [])[:3] if t.get("name")]
            out.append(
                RawCandidate(
                    id="qt-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang="JA",
                    source="qiita.com",
                    url=url,
                    title=title,
                    snippet=body,
                    meta=f"Qiita · ♥ {likes}",
                    extra={"tags": tags or ["Qiita", "JA"]},
                )
            )
    except Exception:
        pass
    return out


async def _search_hn_algolia(client: httpx.AsyncClient, query: str, limit: int = 2) -> list[RawCandidate]:
    """Search Hacker News stories via public Algolia API."""
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://hn.algolia.com/api/v1/search",
            params={"query": query, "tags": "story", "hitsPerPage": limit + 2},
            timeout=5.0,
        )
        if resp.status_code != 200:
            return out
        for hit in resp.json().get("hits", []):
            url = hit.get("url") or f"https://news.ycombinator.com/item?id={hit.get('objectID')}"
            title = (hit.get("title") or "").strip()
            if not title:
                continue
            pts = hit.get("points") or 0
            comments = hit.get("num_comments") or 0
            out.append(
                RawCandidate(
                    id="hn-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang="EN",
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=f"Hacker News discussion ({pts} points, {comments} comments): {title}",
                    meta=f"HN · ▲ {pts} · 💬 {comments}",
                    extra={"tags": ["HackerNews", f"{pts} pts"]},
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out


async def _search_arxiv(client: httpx.AsyncClient, query: str, limit: int = 2) -> list[RawCandidate]:
    """Search arXiv research papers via public Atom API."""
    out: list[RawCandidate] = []
    try:
        clean_q = re.sub(r"[^\w\s-]", " ", query).strip()
        resp = await client.get(
            "https://export.arxiv.org/api/query",
            params={"search_query": f"all:{clean_q}", "start": 0, "max_results": limit},
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        root = ET.fromstring(resp.text)
        ns = {"a": "http://www.w3.org/2005/Atom"}
        for entry in root.findall("a:entry", ns)[:limit]:
            url = (entry.findtext("a:id", "", ns) or "").strip()
            title = re.sub(r"\s+", " ", (entry.findtext("a:title", "", ns) or "")).strip()
            summary = re.sub(r"\s+", " ", (entry.findtext("a:summary", "", ns) or "")).strip()[:340]
            if not url or not title:
                continue
            out.append(
                RawCandidate(
                    id="ax-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang="EN",
                    source="arxiv.org",
                    url=url,
                    title=title,
                    snippet=summary,
                    meta="arXiv · Research Paper",
                    extra={"tags": ["arXiv", "Paper"]},
                )
            )
    except Exception:
        pass
    return out


async def _search_wikipedia(
    client: httpx.AsyncClient,
    lang: str,
    query: str,
    limit: int = 1,
) -> list[RawCandidate]:
    """Multilingual Wikipedia search for global knowledge coverage (ZH, DE, KO, RU, etc.)."""
    sub = WIKI_SUBDOMAINS.get(lang)
    if not sub:
        return []
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            f"https://{sub}.wikipedia.org/w/api.php",
            params={
                "action": "query",
                "list": "search",
                "srsearch": query,
                "srlimit": limit,
                "format": "json",
                "utf8": 1,
            },
            headers={"User-Agent": "Arachnid-Crawler/0.1 (https://github.com/Alizhan-T/crawler)"},
            timeout=5.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json().get("query", {}).get("search", [])[:limit]:
            title = (item.get("title") or "").strip()
            if not title:
                continue
            snippet = re.sub(r"<[^>]+>", "", item.get("snippet") or "").strip()
            url = f"https://{sub}.wikipedia.org/wiki/{urllib.parse.quote(title.replace(' ', '_'))}"
            out.append(
                RawCandidate(
                    id="wk-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang=lang,
                    source=f"{sub}.wikipedia.org",
                    url=url,
                    title=title,
                    snippet=snippet,
                    meta=f"Wikipedia · {lang}",
                    extra={"tags": ["Wikipedia", lang]},
                )
            )
    except Exception:
        pass
    return out
