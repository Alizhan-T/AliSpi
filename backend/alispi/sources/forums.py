"""Community & Q&A forum connectors: Reddit, Stack Overflow, Hacker News."""

from __future__ import annotations

import asyncio
import hashlib
import html
import re
import urllib.parse
import httpx

from ..config import RuntimeConfig
from ..models import RawCandidate


def _domain_of(url: str) -> str:
    try:
        return urllib.parse.urlparse(url).netloc.lower().removeprefix("www.") or "web"
    except Exception:
        return "web"


async def search_forums(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
    wave: int = 1,
    tech_communities: bool = True,
) -> list[RawCandidate]:
    """Search Reddit and, for technical queries, Stack Overflow and Hacker News in parallel."""
    en_q = expanded_queries.get("EN") or next(iter(expanded_queries.values()), "")
    if not en_q:
        return []

    tasks = [_search_reddit(client, en_q, limit=max(2, limit // 2), wave=wave, safe_search=cfg.safe_search)]
    if tech_communities:
        tasks.append(_search_stackoverflow(client, en_q, limit=max(2, limit // 2), wave=wave))
        tasks.append(_search_hn_algolia(client, en_q, limit=max(2, limit // 2), wave=wave))
    batches = await asyncio.gather(*tasks, return_exceptions=True)

    # Interleave across platforms
    valid = [b for b in batches if isinstance(b, list) and b]
    merged: list[RawCandidate] = []
    seen: set[str] = set()
    idx = 0
    while len(merged) < limit and valid:
        progressed = False
        for batch in valid:
            if idx < len(batch):
                c = batch[idx]
                if c.url not in seen:
                    seen.add(c.url)
                    merged.append(c)
                progressed = True
                if len(merged) >= limit:
                    break
        if not progressed:
            break
        idx += 1
    return merged


async def _search_reddit(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
    safe_search: str = "strict",
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    allow_nsfw = safe_search == "off"
    try:
        resp = await client.get(
            "https://www.reddit.com/search.json",
            params={
                "q": query,
                "sort": "relevance",
                "limit": limit + 3,
                "include_over_18": "on" if allow_nsfw else "off",
            },
            headers={"User-Agent": "AliSpiResearchCrawler/0.3 (+https://github.com/Alizhan-T/AliSpi)"},
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        children = resp.json().get("data", {}).get("children", [])
        for child in children:
            d = child.get("data", {})
            if d.get("over_18") and not allow_nsfw:
                continue
            permalink = d.get("permalink")
            title = (d.get("title") or "").strip()
            if not permalink or not title:
                continue
            url = f"https://www.reddit.com{permalink}"
            sub = d.get("subreddit_name_prefixed") or "r/reddit"
            score = d.get("score") or 0
            comments = d.get("num_comments") or 0
            selftext = re.sub(r"\s+", " ", (d.get("selftext") or "")).strip()[:320]
            snippet = selftext or f"Discussion in {sub} ({score} upvotes, {comments} comments): {title}"
            out.append(
                RawCandidate(
                    id="rd-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="forum",
                    lang="EN",
                    source="reddit.com",
                    url=url,
                    title=title,
                    snippet=snippet,
                    meta=f"{sub} · ▲ {score} · 💬 {comments}",
                    wave=wave,
                    extra={"tags": [sub, f"{score}↑"]},
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out


async def _search_stackoverflow(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://api.stackexchange.com/2.3/search/advanced",
            params={
                "order": "desc",
                "sort": "relevance",
                "q": query,
                "site": "stackoverflow",
                "pagesize": limit + 2,
            },
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        for item in resp.json().get("items", []):
            url = item.get("link")
            title = html.unescape((item.get("title") or "").strip())
            if not url or not title:
                continue
            score = item.get("score", 0)
            answers = item.get("answer_count", 0)
            answered = "✓" if item.get("is_answered") else ""
            tags = (item.get("tags") or [])[:3]
            out.append(
                RawCandidate(
                    id="so-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="forum",
                    lang="EN",
                    source="stackoverflow.com",
                    url=url,
                    title=title,
                    snippet=f"Stack Overflow Q&A ({answers} answers, score {score}) tagged {', '.join(tags)}: {title}",
                    meta=f"SO · ▲ {score} · {answers} ans {answered}".strip(),
                    wave=wave,
                    extra={"tags": tags or ["StackOverflow"]},
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out


async def _search_hn_algolia(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://hn.algolia.com/api/v1/search",
            params={"query": query, "tags": "story", "hitsPerPage": limit + 2},
            timeout=5.5,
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
                    type="forum",
                    lang="EN",
                    source=_domain_of(url),
                    url=url,
                    title=title,
                    snippet=f"Hacker News discussion ({pts} points, {comments} comments): {title}",
                    meta=f"HN · ▲ {pts} · 💬 {comments}",
                    wave=wave,
                    extra={"tags": ["HackerNews", f"{pts} pts"]},
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out
