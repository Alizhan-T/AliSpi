"""Scientific & academic paper connectors: OpenAlex (250M+ global works) & arXiv."""

from __future__ import annotations

import asyncio
import hashlib
import re
import xml.etree.ElementTree as ET
import httpx

from ..config import RuntimeConfig
from ..models import RawCandidate
from ..relevance import subject


async def search_papers(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 3,
    wave: int = 1,
) -> list[RawCandidate]:
    """Search OpenAlex and arXiv concurrently for global academic papers."""
    en_q = expanded_queries.get("EN") or next(iter(expanded_queries.values()), "")
    if not en_q:
        return []
    en_q = subject(en_q)

    batches = await asyncio.gather(
        _search_openalex(client, en_q, limit=max(2, limit), wave=wave),
        _search_arxiv(client, en_q, limit=max(2, limit), wave=wave),
        return_exceptions=True,
    )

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


def _reconstruct_abstract(inv_idx: dict | None, max_chars: int = 420) -> str:
    if not isinstance(inv_idx, dict) or not inv_idx:
        return ""
    pairs: list[tuple[int, str]] = []
    for word, positions in inv_idx.items():
        if isinstance(positions, list):
            for pos in positions:
                if isinstance(pos, int):
                    pairs.append((pos, word))
    pairs.sort(key=lambda x: x[0])
    text = " ".join(w for _, w in pairs)
    if len(text) > max_chars:
        text = text[: max_chars - 1].rsplit(" ", 1)[0] + "…"
    return text


async def _search_openalex(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://api.openalex.org/works",
            params={"search": query, "per-page": limit + 2},
            headers={"User-Agent": "AliSpiCrawler/0.3 (https://github.com/Alizhan-T/AliSpi)"},
            timeout=6.0,
        )
        if resp.status_code != 200:
            return out
        for work in resp.json().get("results", []):
            title = (work.get("display_name") or "").strip()
            doi = work.get("doi")
            primary_loc = work.get("primary_location") or {}
            url = primary_loc.get("landing_page_url") or doi or work.get("id")
            if not url or not title:
                continue
            year = work.get("publication_year") or ""
            cited = work.get("cited_by_count") or 0
            lang = (work.get("language") or "en").upper()[:2]
            abstract = _reconstruct_abstract(work.get("abstract_inverted_index"))
            snippet = abstract or f"Academic publication ({year}, cited {cited} times): {title}"
            out.append(
                RawCandidate(
                    id="oa-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="paper",
                    lang=lang if lang in ("EN", "ZH", "JA", "DE", "KO", "FR", "ES", "PT", "IT", "RU") else "EN",
                    source="openalex.org",
                    url=url,
                    title=title,
                    snippet=snippet,
                    meta=f"OpenAlex · {year} · Cited {cited}",
                    wave=wave,
                    extra={
                        "tags": ["Paper", str(year), f"Cited {cited}"],
                        "authors": [
                            a["author"]["display_name"] for a in work.get("authorships") or [] if (a.get("author") or {}).get("display_name")
                        ][:20],
                        "venue": (primary_loc.get("source") or {}).get("display_name") or "",
                        "year": year,
                        "cited": cited,
                        "doi": doi or "",
                        "pdf": (work.get("best_oa_location") or {}).get("pdf_url") or primary_loc.get("pdf_url") or "",
                    },
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out


async def _search_arxiv(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
) -> list[RawCandidate]:
    out: list[RawCandidate] = []
    try:
        clean_q = re.sub(r"[^\w\s-]", " ", query).strip()
        resp = await client.get(
            "https://export.arxiv.org/api/query",
            params={"search_query": f"all:{clean_q}", "start": 0, "max_results": limit},
            timeout=6.5,
        )
        if resp.status_code != 200:
            return out
        root = ET.fromstring(resp.text)
        ns = {"a": "http://www.w3.org/2005/Atom"}
        for entry in root.findall("a:entry", ns)[:limit]:
            url = (entry.findtext("a:id", "", ns) or "").strip()
            title = re.sub(r"\s+", " ", (entry.findtext("a:title", "", ns) or "")).strip()
            summary = re.sub(r"\s+", " ", (entry.findtext("a:summary", "", ns) or "")).strip()[:420]
            published = (entry.findtext("a:published", "", ns) or "")[:4]
            if not url or not title:
                continue
            out.append(
                RawCandidate(
                    id="ax-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="paper",
                    lang="EN",
                    source="arxiv.org",
                    url=url,
                    title=title,
                    snippet=summary,
                    meta=f"arXiv · {published}".strip(" ·"),
                    wave=wave,
                    extra={
                        "tags": ["arXiv", published or "Preprint"],
                        "authors": [(a.findtext("a:name", "", ns) or "").strip() for a in entry.findall("a:author", ns)][:20],
                        "venue": "arXiv",
                        "year": published,
                        "pdf": url.replace("http://", "https://").replace("/abs/", "/pdf/") if "/abs/" in url else "",
                    },
                )
            )
    except Exception:
        pass
    return out
