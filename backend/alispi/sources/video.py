"""Multilingual video connectors: YouTube (+ real captions) & Bilibili (ZH)."""

from __future__ import annotations

import asyncio
import hashlib
import json
import re
import urllib.parse
import xml.etree.ElementTree as ET
import httpx
from ddgs import DDGS

from ..config import RuntimeConfig
from ..models import RawCandidate
from ..relevance import tidy_title
from ..safety import has_adult_intent
from .browser import normalize_video_url
from .web import DDG_REGIONS, _ddgs_text_sync

YT_LANG_HEADERS = {
    "EN": "en-US,en;q=0.9",
    "RU": "ru-RU,ru;q=0.9",
    "JA": "ja-JP,ja;q=0.9",
    "ZH": "zh-CN,zh;q=0.9",
    "DE": "de-DE,de;q=0.9",
    "KO": "ko-KR,ko;q=0.9",
    "FR": "fr-FR,fr;q=0.9",
    "ES": "es-ES,es;q=0.9",
    "PT": "pt-BR,pt;q=0.9",
    "IT": "it-IT,it;q=0.9",
}


async def search_youtube(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
    wave: int = 1,
) -> list[RawCandidate]:
    """Search YouTube, global web videos (via ddgs), and Bilibili (ZH) concurrently."""
    en_q = expanded_queries.get("EN") or next(iter(expanded_queries.values()), "")
    skip_yt_family = cfg.safe_search == "off" and any(
        has_adult_intent(q) for q in expanded_queries.values()
    )
    tasks: list = []
    if not skip_yt_family:
        tasks.append(_search_youtube_only(client, cfg, expanded_queries, limit=limit, wave=wave))
    if "RU" in expanded_queries and expanded_queries["RU"].lower() != en_q.lower():
        tasks.append(
            _search_ddgs_videos(
                "RU",
                expanded_queries["RU"],
                limit=max(2, limit) if skip_yt_family else 2,
                wave=wave,
                safe_search=cfg.safe_search,
                skip_yt_family=skip_yt_family,
            )
        )
    tasks.append(
        _search_ddgs_videos(
            "EN",
            en_q,
            limit=max(2, limit),
            wave=wave,
            safe_search=cfg.safe_search,
            skip_yt_family=skip_yt_family,
        )
    )
    if "ZH" in expanded_queries and not skip_yt_family:
        tasks.append(_search_bilibili(client, expanded_queries["ZH"], limit=2, wave=wave))

    batches = await asyncio.gather(*tasks, return_exceptions=True)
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


def _ddgs_videos_sync(query: str, region: str, safesearch: str, max_results: int, page: int = 1) -> list[dict]:
    import time

    for attempt in range(2):
        try:
            rows = list(DDGS().videos(query, region=region, safesearch=safesearch, max_results=max_results, page=page) or [])
            if rows:
                return rows
        except Exception:
            pass
        if attempt == 0:
            time.sleep(0.5)
    return []


async def _search_ddgs_videos(
    lang: str,
    query: str,
    limit: int = 3,
    wave: int = 1,
    safe_search: str = "strict",
    skip_yt_family: bool = False,
    page: int = 1,
) -> list[RawCandidate]:
    if not query.strip():
        return []
    ss = "on" if safe_search == "strict" else ("moderate" if safe_search == "moderate" else "off")
    region = "ru-ru" if lang == "RU" else "us-en"
    rows = await asyncio.to_thread(_ddgs_videos_sync, query, region, ss, limit + (6 if skip_yt_family else 2), page)
    out: list[RawCandidate] = []
    for row in rows:
        url = (row.get("content") or row.get("url") or "").strip()
        title = tidy_title(row.get("title") or "")
        if not url.startswith("http") or not title:
            continue
        dom = urllib.parse.urlparse(url).netloc.lower().removeprefix("www.") or "video"
        if dom.startswith("live."):
            continue  # a channel on air, not a recording
        if skip_yt_family and any(h in dom for h in ("youtube.com", "youtu.be", "bilibili.com")):
            continue
        duration = (row.get("duration") or "Video").strip()
        uploader = (row.get("uploader") or row.get("publisher") or dom).strip()
        desc = (row.get("description") or "").strip()[:320]
        extra: dict = {"channel": uploader, "duration": duration}
        yt_m = re.search(r"(?:v=|youtu\.be/)([A-Za-z0-9_-]{11})", url)
        if yt_m:
            extra["video_id"] = yt_m.group(1)
        out.append(
            RawCandidate(
                id="vd-" + hashlib.md5(url.encode()).hexdigest()[:8],
                type="video",
                lang=lang,
                source=dom,
                url=url,
                title=title,
                snippet=desc or f"Video on {dom} by {uploader} ({duration}).",
                meta=f"{duration} · {uploader}",
                wave=wave,
                extra=extra,
            )
        )
        if len(out) >= limit:
            break
    return out


# Every round asks differently: (words added to the query, sites worth asking directly, page of results)
_ROUNDS: tuple[tuple[dict[str, str], dict[str, tuple[str, ...]], int], ...] = (
    ({"RU": "видео", "EN": "video"}, {"RU": ("rutube.ru", "vkvideo.ru"), "EN": ("dailymotion.com", "vimeo.com")}, 1),
    ({"RU": "смотреть онлайн", "EN": "watch online"}, {"RU": ("dzen.ru", "ok.ru"), "EN": ("rumble.com", "archive.org")}, 1),
    ({"RU": "видео", "EN": "video"}, {"RU": ("my.mail.ru",), "EN": ("odysee.com", "tiktok.com")}, 2),
    ({"RU": "ролик hd", "EN": "full video hd"}, {}, 1),
    ({"RU": "смотреть онлайн", "EN": "watch online"}, {}, 2),
    ({"RU": "видео", "EN": "video"}, {}, 3),
)
SEARCH_ROUNDS = len(_ROUNDS)


async def search_other_sites(
    cfg: RuntimeConfig, expanded_queries: dict[str, str], number: int = 0
) -> tuple[list[RawCandidate], list[RawCandidate]]:
    """One more round of search when videos are still missing: (videos outside YouTube, pages that may hold one)."""
    adult = cfg.safe_search == "off"
    safe = {"strict": "on", "moderate": "moderate"}.get(cfg.safe_search, "off")
    words, sites, page = _ROUNDS[number]
    tasks: list = []
    for lang, query in list(expanded_queries.items())[:2]:
        if number < 3:
            tasks.append(
                _search_ddgs_videos(lang, query, limit=40, safe_search=cfg.safe_search, skip_yt_family=True, page=number + 1)
            )
        tasks.append(_search_ddgs_pages(lang, f"{query} {words.get(lang, words['EN'])}", safe, page))
        if not adult:
            tasks += [_search_ddgs_pages(lang, f"{query} site:{site}", safe) for site in sites.get(lang, ())]
    batches = await asyncio.gather(*tasks, return_exceptions=True)
    videos: list[RawCandidate] = []
    pages: list[RawCandidate] = []
    seen: set[str] = set()
    for cand in (c for batch in batches if isinstance(batch, list) for c in batch):
        host = urllib.parse.urlparse(cand.url).netloc.lower()
        if cand.url in seen or any(h in host for h in ("youtube.", "youtu.be", "wikipedia.org")):
            continue
        seen.add(cand.url)
        (videos if cand.type == "video" else pages).append(cand)
    return videos, pages


async def _search_ddgs_pages(lang: str, text: str, safesearch: str, page: int = 1) -> list[RawCandidate]:
    rows = await asyncio.to_thread(_ddgs_text_sync, text, DDG_REGIONS.get(lang, "wt-wt"), safesearch, 25, page)
    out: list[RawCandidate] = []
    for row in rows:
        url, title = (row.get("href") or "").strip(), tidy_title(row.get("title") or "")
        if not url.startswith("http") or not title:
            continue
        video = normalize_video_url(url)
        host = urllib.parse.urlparse(url).netloc.lower().removeprefix("www.")
        out.append(
            RawCandidate(
                id="vm-" + hashlib.md5(url.encode()).hexdigest()[:8],
                type="video" if video else "article",
                lang=lang,
                source=host,
                url=video or url,
                title=title,
                snippet=(row.get("body") or title).strip(),
                meta=f"Video · {host}",
            )
        )
    return out


async def _search_youtube_only(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
    wave: int = 1,
) -> list[RawCandidate]:
    query_order = list(expanded_queries)[:3]  # the query's own language comes first
    if not query_order:
        query_order = list(expanded_queries.keys())[:2]

    seen_ids: set[str] = set()
    results: list[RawCandidate] = []
    per_lang = max(1, (limit + len(query_order) - 1) // len(query_order))

    for lang in query_order:
        q = expanded_queries[lang]
        try:
            resp = await client.get(
                "https://www.youtube.com/results",
                params={"search_query": q},
                headers={
                    "User-Agent": (
                        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
                    ),
                    "Accept-Language": YT_LANG_HEADERS.get(lang, "en-US,en;q=0.9"),
                },
                timeout=cfg.http_timeout,
            )
            if resp.status_code != 200:
                continue

            data = _extract_yt_initial_data(resp.text)
            if not data:
                continue

            added = 0
            for v in _walk_video_renderers(data):
                vid = v.get("videoId")
                if not vid or vid in seen_ids:
                    continue
                seen_ids.add(vid)
                title = _yt_text(v.get("title"))
                if not title:
                    continue
                channel = _yt_text(v.get("ownerText")) or _yt_text(v.get("longBylineText")) or "YouTube"
                duration = _yt_text(v.get("lengthText")) or "Video"
                views = _yt_text(v.get("shortViewCountText")) or ""
                desc_snippet = ""
                for s_item in v.get("detailedMetadataSnippets", []):
                    t = _yt_text(s_item.get("snippetText"))
                    if t:
                        desc_snippet = t
                        break

                meta_parts = [duration, channel]
                if views:
                    meta_parts.append(views)

                cid = "yt-" + hashlib.md5(vid.encode()).hexdigest()[:8]
                results.append(
                    RawCandidate(
                        id=cid,
                        type="video",
                        lang=lang,
                        source="youtube.com",
                        url=f"https://www.youtube.com/watch?v={vid}",
                        title=title,
                        snippet=desc_snippet or f"Video by {channel} ({duration}).",
                        meta=" · ".join(meta_parts),
                        wave=wave,
                        extra={
                            "video_id": vid,
                            "channel": channel,
                            "duration": duration,
                        },
                    )
                )
                added += 1
                if added >= per_lang or len(results) >= limit:
                    break
        except Exception:
            continue
        if len(results) >= limit:
            break

    return results


async def _search_bilibili(
    client: httpx.AsyncClient,
    query: str,
    limit: int = 2,
    wave: int = 1,
) -> list[RawCandidate]:
    """Search Bilibili for Chinese technical tutorials and demos."""
    out: list[RawCandidate] = []
    try:
        resp = await client.get(
            "https://api.bilibili.com/x/web-interface/search/type",
            params={"search_type": "video", "keyword": query, "page": 1, "page_size": limit + 2},
            headers={
                "User-Agent": (
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
                ),
                "Referer": "https://search.bilibili.com/",
            },
            timeout=5.5,
        )
        if resp.status_code != 200:
            return out
        items = resp.json().get("data", {}).get("result", [])
        if not isinstance(items, list):
            return out
        for v in items:
            bvid = v.get("bvid")
            raw_title = re.sub(r"<[^>]+>", "", v.get("title") or "").strip()
            if not bvid or not raw_title:
                continue
            url = f"https://www.bilibili.com/video/{bvid}"
            author = (v.get("author") or "Bilibili").strip()
            duration = (v.get("duration") or "Video").strip()
            desc = re.sub(r"\s+", " ", (v.get("description") or "")).strip()[:320]
            play = v.get("play") or 0
            out.append(
                RawCandidate(
                    id="bl-" + hashlib.md5(url.encode()).hexdigest()[:8],
                    type="video",
                    lang="ZH",
                    source="bilibili.com",
                    url=url,
                    title=raw_title,
                    snippet=desc or f"Bilibili video by {author} ({duration}).",
                    meta=f"{duration} · {author} · ▶ {play:,}",
                    wave=wave,
                    extra={"channel": author, "duration": duration, "tags": ["Bilibili", "ZH"]},
                )
            )
            if len(out) >= limit:
                break
    except Exception:
        pass
    return out


async def enrich_youtube_transcript(
    client: httpx.AsyncClient,
    candidate: RawCandidate,
) -> RawCandidate:
    """Extract real captions/timestamps directly from YouTube watch page."""
    vid = candidate.extra.get("video_id")
    if not vid:
        return candidate

    try:
        resp = await client.get(
            f"https://www.youtube.com/watch?v={vid}",
            headers={
                "User-Agent": (
                    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
                ),
                "Accept-Language": "en-US,en;q=0.9",
            },
            timeout=5.0,
        )
        if resp.status_code != 200:
            return candidate

        match = re.search(r'"captionTracks":(\[.*?\])', resp.text)
        if not match:
            return candidate

        tracks = json.loads(match.group(1))
        if not tracks or not isinstance(tracks, list):
            return candidate

        base_url = tracks[0].get("baseUrl")
        if not base_url:
            return candidate

        cap_resp = await client.get(base_url, timeout=4.5)
        if cap_resp.status_code != 200 or not cap_resp.text.strip():
            return candidate

        root = ET.fromstring(cap_resp.text)
        segments: list[tuple[float, str]] = []
        for elem in root.findall(".//text"):
            start = float(elem.attrib.get("start", "0") or 0)
            txt = re.sub(r"\s+", " ", "".join(elem.itertext())).strip()
            if txt:
                segments.append((start, txt))

        if segments:
            excerpt = " ".join(txt for _, txt in segments[:24])
            if len(excerpt) > 540:
                excerpt = excerpt[:539].rsplit(" ", 1)[0] + "…"
            candidate.snippet = excerpt

            picks = [segments[0]]
            if len(segments) >= 6:
                picks.append(segments[len(segments) // 3])
                picks.append(segments[(2 * len(segments)) // 3])
            timestamps = [f"{_fmt_time(st)} — {tx[:48]}" for st, tx in picks]
            candidate.extra["timestamps"] = timestamps
            candidate.extra["has_transcript"] = True
            candidate.meta = f"{candidate.meta} · CC"
    except Exception:
        pass
    return candidate


def _fmt_time(seconds: float) -> str:
    total = max(0, int(seconds))
    m, s = divmod(total, 60)
    return f"{m:02d}:{s:02d}"


def _extract_yt_initial_data(html_text: str) -> dict | None:
    patterns = [
        r"var ytInitialData\s*=\s*(\{.*?\});\s*</script>",
        r'window\["ytInitialData"\]\s*=\s*(\{.*?\});',
    ]
    for pat in patterns:
        m = re.search(pat, html_text, re.S)
        if m:
            try:
                return json.loads(m.group(1))
            except Exception:
                continue
    return None


def _walk_video_renderers(obj: object, out: list[dict] | None = None) -> list[dict]:
    if out is None:
        out = []
    if len(out) >= 12:
        return out
    if isinstance(obj, dict):
        if "videoRenderer" in obj and isinstance(obj["videoRenderer"], dict):
            out.append(obj["videoRenderer"])
            return out
        for v in obj.values():
            _walk_video_renderers(v, out)
    elif isinstance(obj, list):
        for item in obj:
            _walk_video_renderers(item, out)
    return out


def _yt_text(node: object) -> str:
    if not isinstance(node, dict):
        return ""
    if "simpleText" in node and isinstance(node["simpleText"], str):
        return node["simpleText"].strip()
    runs = node.get("runs")
    if isinstance(runs, list):
        return "".join(r.get("text", "") for r in runs if isinstance(r, dict)).strip()
    return ""
