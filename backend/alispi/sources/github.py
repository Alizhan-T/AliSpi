"""GitHub repository & Hugging Face AI Hub connectors."""

from __future__ import annotations

import asyncio
import base64
import hashlib
import math
import re
import httpx

from ..config import RuntimeConfig
from ..enrich import repo_facts
from ..models import RawCandidate
from ..relevance import detect_lang, query_stems, score


_GENERIC_WORDS = frozenset({"tutorial", "guide", "example", "examples", "course", "free", "open", "source", "simple", "complete"})


def _simplified_queries(query: str) -> list[str]:
    """GitHub requires every word to match, so prepare shorter fallbacks for long queries."""
    words = query.split()
    core = [w for w in words if w.lower() not in _GENERIC_WORDS and query_stems(w)] or words
    variants = [query, " ".join(core), " ".join(core[:3])]
    return list(dict.fromkeys(v for v in variants if v))


async def search_github(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
    wave: int = 1,
) -> list[RawCandidate]:
    """Search GitHub repositories and Hugging Face models concurrently."""
    en_q = expanded_queries.get("EN") or next(iter(expanded_queries.values()), "")
    gh_task = _search_github_repos(client, cfg, expanded_queries, limit=max(2, limit), wave=wave)
    hf_task = _search_huggingface(client, en_q, limit=1, wave=wave)

    gh_res, hf_res = await asyncio.gather(gh_task, hf_task, return_exceptions=True)
    combined: list[RawCandidate] = []
    if isinstance(gh_res, list):
        combined.extend(gh_res[: max(1, limit - 1)])
    if isinstance(hf_res, list):
        combined.extend(hf_res)
    if isinstance(gh_res, list) and len(combined) < limit:
        for item in gh_res:
            if item.url not in {c.url for c in combined}:
                combined.append(item)
            if len(combined) >= limit:
                break
    return combined[:limit]


async def _search_github_repos(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
    wave: int = 1,
) -> list[RawCandidate]:
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "AliSpi-Crawler/0.3",
    }
    if cfg.github_token:
        headers["Authorization"] = f"Bearer {cfg.github_token}"

    query_pairs: list[tuple[str, str]] = []
    if "EN" in expanded_queries:
        query_pairs.append(("EN", expanded_queries["EN"]))
    for lang in ("ZH", "JA", "RU", "DE", "FR", "ES"):
        if lang in expanded_queries and len(query_pairs) < 2:
            q_val = expanded_queries[lang]
            if not query_pairs or q_val.lower() != query_pairs[0][1].lower():
                query_pairs.append((lang, q_val))
    if not query_pairs:
        first_lang, first_q = next(iter(expanded_queries.items()))
        query_pairs.append((first_lang, first_q))

    seen_urls: set[str] = set()
    candidates: list[RawCandidate] = []

    for q_lang, q_text in query_pairs:
        clean_q = re.sub(r"\b(видео|video|youtube|github|гитхаб|коды|код|и|или|and|or|\+)\b", " ", q_text, flags=re.I)
        clean_q = re.sub(r"\s+", " ", clean_q).strip() or q_text
        try:
            items: list[dict] = []
            for attempt in _simplified_queries(clean_q):
                # No "sort": GitHub's default order is best match, sorting by stars buries the relevant ones
                resp = await client.get(
                    "https://api.github.com/search/repositories",
                    headers=headers,
                    params={"q": attempt, "per_page": 20},
                    timeout=cfg.http_timeout,
                )
                if resp.status_code != 200:
                    break
                items = resp.json().get("items", [])
                if items:
                    break
            for repo in items:
                url = repo.get("html_url")
                if not url or url in seen_urls:
                    continue
                seen_urls.add(url)
                full_name = repo.get("full_name", "")
                desc = (repo.get("description") or "").strip()
                stars = repo.get("stargazers_count", 0)
                prog_lang = repo.get("language") or "Code"
                topics = (repo.get("topics") or [])[:4]
                detected = detect_lang(f"{full_name} {desc}")
                lang_tag = detected if detected != "EN" else q_lang

                cid = "gh-" + hashlib.md5(url.encode()).hexdigest()[:8]
                candidates.append(
                    RawCandidate(
                        id=cid,
                        type="github",
                        lang=lang_tag,
                        source="github.com",
                        url=url,
                        title=full_name,
                        snippet=desc or f"Repository {full_name} written in {prog_lang}.",
                        meta=f"★ {stars:,} · {prog_lang}",
                        wave=wave,
                        extra={
                            **repo_facts(repo),
                            "full_name": full_name,
                            "language": prog_lang,
                            "topics": topics,
                            "code": f"git clone {url}.git",
                        },
                    )
                )
        except Exception:
            continue

    # Relevance first; popularity only separates equally relevant repositories
    candidates.sort(
        key=lambda c: score(c, expanded_queries) + 0.02 * math.log10(1 + c.extra["stars"]),
        reverse=True,
    )
    return candidates[:limit]


async def _search_huggingface(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 1,
    wave: int = 1,
) -> list[RawCandidate]:
    """Search Hugging Face Hub for open AI models relevant to the query."""
    out: list[RawCandidate] = []
    if not query.strip():
        return out
    try:
        resp = await client.get(
            "https://huggingface.co/api/models",
            params={"search": query, "sort": "downloads", "direction": -1, "limit": limit + 1},
            timeout=5.0,
        )
        if resp.status_code != 200:
            return out
        for model in resp.json()[:limit]:
            mid = model.get("id") or model.get("modelId")
            if not mid:
                continue
            url = f"https://huggingface.co/{mid}"
            downloads = model.get("downloads") or 0
            likes = model.get("likes") or 0
            pipeline = model.get("pipeline_tag") or "AI Model"
            tags = [t for t in (model.get("tags") or []) if len(t) < 22][:4]
            out.append(
                RawCandidate(
                    id="hf-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="github",
                    lang="EN",
                    source="huggingface.co",
                    url=url,
                    title=mid,
                    snippet=f"Hugging Face {pipeline} model ({downloads:,} downloads, {likes} likes). Tags: {', '.join(tags)}.",
                    meta=f"HF · ↓ {downloads:,} · ♥ {likes}",
                    wave=wave,
                    extra={
                        "code": f"huggingface-cli download {mid}",
                        "tags": tags or ["HuggingFace", pipeline],
                    },
                )
            )
    except Exception:
        pass
    return out


async def enrich_github_readme(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    candidate: RawCandidate,
) -> RawCandidate:
    """Fetch readable paragraphs from repository README.md for highlighting & synthesis."""
    full_name = candidate.extra.get("full_name")
    if not full_name:
        return candidate

    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "AliSpi-Crawler/0.3",
    }
    if cfg.github_token:
        headers["Authorization"] = f"Bearer {cfg.github_token}"

    try:
        resp = await client.get(
            f"https://api.github.com/repos/{full_name}/readme",
            headers=headers,
            timeout=4.5,
        )
        if resp.status_code == 200:
            content_b64 = resp.json().get("content", "")
            raw_md = base64.b64decode(content_b64).decode("utf-8", errors="ignore")
            raw_md = re.sub(r"```.*?```", " ", raw_md, flags=re.S)
            raw_md = re.sub(r"!\[[^\]]*\]\([^)]+\)", " ", raw_md)
            raw_md = re.sub(r"<[^>]+>", " ", raw_md)
            raw_md = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", raw_md)
            lines = [re.sub(r"^[#>*\-\s]+", "", ln).strip() for ln in raw_md.splitlines()]
            useful = [ln for ln in lines if len(ln) >= 35 and not ln.lower().startswith("http")]
            if useful:
                excerpt = " ".join(useful[:6])
                if len(excerpt) > 680:
                    excerpt = excerpt[:679].rsplit(" ", 1)[0] + "…"
                if len(excerpt) > len(candidate.snippet):
                    candidate.snippet = excerpt
    except Exception:
        pass
    return candidate
