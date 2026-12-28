"""GitHub repository search & README excerpt connector."""

from __future__ import annotations

import base64
import hashlib
import re
import httpx

from ..config import RuntimeConfig
from ..models import RawCandidate


def _detect_script_lang(text: str) -> str:
    if re.search(r"[\u3040-\u30ff]", text):
        return "JA"
    if re.search(r"[\uac00-\ud7af]", text):
        return "KO"
    if re.search(r"[\u4e00-\u9fff]", text):
        return "ZH"
    if re.search(r"[а-яА-ЯёЁ]", text):
        return "RU"
    return "EN"


async def search_github(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
) -> list[RawCandidate]:
    """Search GitHub repositories using English and localized queries."""
    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "Arachnid-Crawler/0.1",
    }
    if cfg.github_token:
        headers["Authorization"] = f"Bearer {cfg.github_token}"

    # Prioritize EN query, plus a second non-EN query if available
    query_pairs: list[tuple[str, str]] = []
    if "EN" in expanded_queries:
        query_pairs.append(("EN", expanded_queries["EN"]))
    for lang in ("ZH", "JA", "RU", "DE"):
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
        # Trim very noisy words so GitHub search returns strong repo matches
        clean_q = re.sub(r"\b(видео|video|youtube|github|гитхаб|коды|код|и|или|and|or|\+)\b", " ", q_text, flags=re.I)
        clean_q = re.sub(r"\s+", " ", clean_q).strip() or q_text
        try:
            resp = await client.get(
                "https://api.github.com/search/repositories",
                headers=headers,
                params={"q": clean_q, "sort": "stars", "order": "desc", "per_page": max(limit, 5)},
                timeout=cfg.http_timeout,
            )
            if resp.status_code != 200:
                continue
            items = resp.json().get("items", [])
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
                detected = _detect_script_lang(f"{full_name} {desc}")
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
                        extra={
                            "full_name": full_name,
                            "stars": stars,
                            "language": prog_lang,
                            "topics": topics,
                            "code": f"git clone {url}.git",
                        },
                    )
                )
                if len(candidates) >= limit:
                    return candidates
        except Exception:
            continue

    return candidates


async def enrich_github_readme(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    candidate: RawCandidate,
) -> RawCandidate:
    """Fetch top readable lines from repository README.md for richer summarization."""
    full_name = candidate.extra.get("full_name")
    if not full_name:
        return candidate

    headers = {
        "Accept": "application/vnd.github+json",
        "User-Agent": "Arachnid-Crawler/0.1",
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
            # Strip markdown badges, images, HTML tags, code fences
            raw_md = re.sub(r"```.*?```", " ", raw_md, flags=re.S)
            raw_md = re.sub(r"!\[[^\]]*\]\([^)]+\)", " ", raw_md)
            raw_md = re.sub(r"<[^>]+>", " ", raw_md)
            raw_md = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", raw_md)
            lines = [
                re.sub(r"^[#>*\-\s]+", "", ln).strip()
                for ln in raw_md.splitlines()
            ]
            useful = [ln for ln in lines if len(ln) >= 35 and not ln.lower().startswith("http")]
            if useful:
                excerpt = " ".join(useful[:3])
                if len(excerpt) > 360:
                    excerpt = excerpt[:359].rsplit(" ", 1)[0] + "…"
                if len(excerpt) > len(candidate.snippet):
                    candidate.snippet = excerpt
    except Exception:
        pass
    return candidate
