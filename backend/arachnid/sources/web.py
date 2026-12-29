"""Multilingual web & engineering blog connectors (10 languages + SearXNG 70+ engines)."""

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
    "FR": "fr-fr",
    "ES": "es-es",
    "PT": "br-pt",
    "IT": "it-it",
}

WIKI_SUBDOMAINS = {
    "EN": "en",
    "RU": "ru",
    "JA": "ja",
    "ZH": "zh",
    "DE": "de",
    "KO": "ko",
    "FR": "fr",
    "ES": "es",
    "PT": "pt",
    "IT": "it",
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
    wave: int = 1,
) -> list[RawCandidate]:
    """Run multilingual web & tech blog search across open engines in parallel."""
    tasks: list = []

    if cfg.searxng_url:
        for lang, q in list(expanded_queries.items())[:6]:
            tasks.append(_search_searxng(client, cfg.searxng_url, lang, q, per_lang=2, wave=wave, safe_search=cfg.safe_search))
    elif cfg.tavily_api_key:
        for lang, q in list(expanded_queries.items())[:4]:
            tasks.append(_search_tavily(client, cfg.tavily_api_key, lang, q, per_lang=2, wave=wave))
    else:
        for lang, q in list(expanded_queries.items())[:6]:
            tasks.append(_search_ddg_html(client, lang, q, per_lang=2, wave=wave, safe_search=cfg.safe_search))

        if "JA" in expanded_queries:
            tasks.append(_search_qiita(client, expanded_queries["JA"], limit=2, wave=wave))
        if "RU" in expanded_queries:
            tasks.append(_search_habr_rss(client, expanded_queries["RU"], limit=2, wave=wave))
        if "EN" in expanded_queries:
            tasks.append(_search_devto(client, expanded_queries["EN"], limit=2, wave=wave))
        for lang in ("ZH", "DE", "KO", "FR", "ES", "PT", "IT", "RU"):
            if lang in expanded_queries:
                tasks.append(_search_wikipedia(client, lang, expanded_queries[lang], limit=1, wave=wave))

    batches = await asyncio.gather(*tasks, return_exceptions=True)

    by_lang: dict[str, list[RawCandidate]] = {}
    seen_urls: set[str] = set()
    for batch in batches:
        if not isinstance(batch, list):
            continue
        for cand in batch:
            norm_url = cand.url.rstrip("/")
            if norm_url in seen_urls:
                continue
            dom = _domain_of(cand.url)
            if any(skip in dom for skip in ("github.com", "youtube.com", "youtu.be", "reddit.com", "stackoverflow.com")):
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
    wave: int = 1,
    safe_search: str = "strict",
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    ss_level = 2 if safe_search == "strict" else (1 if safe_search == "moderate" else 0)
    try:
        resp = await client.get(
            f"{base_url}/search",
            params={"q": query, "format": "json", "language": lang.lower(), "safesearch": ss_level},
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json().get("results", [])[:per_lang]:
            url = item.get("url")
            title = (item.get("title") or "").strip()
            if not url or not title:
                continue
            engine_name = item.get("engine") or "SearXNG"
            out.append(
                RawCandidate(
                    id="sx-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang=lang,
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=(item.get("content") or "").strip(),
                    meta=f"SearXNG ({engine_name}) · {lang}",
                    wave=wave,
                    extra={"tags": ["SearXNG", engine_name, lang]},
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
    wave: int = 1,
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
                    snippet=(item.get("content") or "").strip()[:420],
                    meta=f"Tavily · {lang}",
                    wave=wave,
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
    wave: int = 1,
    safe_search: str = "strict",
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    kp_val = "1" if safe_search == "strict" else ("-1" if safe_search == "moderate" else "-2")
    try:
        resp = await client.post(
            "https://html.duckduckgo.com/html/",
            data={"q": query, "kl": DDG_REGIONS.get(lang, "us-en"), "kp": kp_val},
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
                    wave=wave,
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


async def _search_qiita(client: httpx.AsyncClient, query: str, limit: int = 2, wave: int = 1) -> list[RawCandidate]:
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
            body = re.sub(r"\s+", " ", body).strip()[:420]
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
                    wave=wave,
                    extra={"tags": tags or ["Qiita", "JA"]},
                )
            )
    except Exception:
        pass
    return out


async def _search_habr_rss(client: httpx.AsyncClient, query: str, limit: int = 2, wave: int = 1) -> list[RawCandidate]:
    """Search Russian engineering articles on Habr via public RSS search feed."""
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://habr.com/ru/rss/search/",
            params={"q": query, "order_by": "relevance", "target_type": "posts"},
            headers={"User-Agent": "ArachnidCrawler/0.2"},
            timeout=5.5,
        )
        if resp.status_code != 200:
            return out
        root = ET.fromstring(resp.text)
        for item in root.findall(".//item")[:limit]:
            title = (item.findtext("title") or "").strip()
            url = (item.findtext("link") or "").strip()
            raw_desc = item.findtext("description") or ""
            desc = BeautifulSoup(raw_desc, "html.parser").get_text(" ", strip=True)
            desc = re.sub(r"\s+", " ", desc).strip()[:400]
            if not url or not title:
                continue
            out.append(
                RawCandidate(
                    id="hb-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang="RU",
                    source="habr.com",
                    url=url,
                    title=title,
                    snippet=desc or title,
                    meta="Habr · RU",
                    wave=wave,
                    extra={"tags": ["Habr", "RU"]},
                )
            )
    except Exception:
        pass
    return out


async def _search_devto(client: httpx.AsyncClient, query: str, limit: int = 2, wave: int = 1) -> list[RawCandidate]:
    """Search Dev.to technical articles using the primary keyword tag."""
    out: list[RawCandidate] = []
    tokens = [t.lower() for t in re.findall(r"[A-Za-z0-9]{3,}", query) if t.lower() not in {"the", "and", "for", "with", "how"}]
    if not tokens:
        return out
    try:
        resp = await client.get(
            "https://dev.to/api/articles",
            params={"tag": tokens[0], "per_page": limit + 2, "top": 365},
            timeout=5.0,
        )
        if resp.status_code != 200:
            return out
        for art in resp.json()[:limit]:
            url = art.get("url")
            title = (art.get("title") or "").strip()
            if not url or not title:
                continue
            desc = (art.get("description") or "").strip()
            reactions = art.get("positive_reactions_count") or 0
            tags = (art.get("tag_list") or [])[:3]
            out.append(
                RawCandidate(
                    id="dv-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="article",
                    lang="EN",
                    source="dev.to",
                    url=url,
                    title=title,
                    snippet=desc or title,
                    meta=f"DEV · ♥ {reactions}",
                    wave=wave,
                    extra={"tags": tags or ["dev.to"]},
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
    wave: int = 1,
) -> list[RawCandidate]:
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
            headers={"User-Agent": "Arachnid-Crawler/0.2 (https://github.com/Alizhan-T/crawler)"},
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
                    wave=wave,
                    extra={"tags": ["Wikipedia", lang]},
                )
            )
    except Exception:
        pass
    return out
