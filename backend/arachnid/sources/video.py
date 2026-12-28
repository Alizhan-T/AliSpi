"""YouTube multilingual video search & caption transcript connector (zero API keys)."""

from __future__ import annotations

import hashlib
import json
import re
import xml.etree.ElementTree as ET
import httpx

from ..config import RuntimeConfig
from ..models import RawCandidate

YT_LANG_HEADERS = {
    "EN": "en-US,en;q=0.9",
    "RU": "ru-RU,ru;q=0.9",
    "JA": "ja-JP,ja;q=0.9",
    "ZH": "zh-CN,zh;q=0.9",
    "DE": "de-DE,de;q=0.9",
    "KO": "ko-KR,ko;q=0.9",
}


async def search_youtube(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    expanded_queries: dict[str, str],
    limit: int = 4,
) -> list[RawCandidate]:
    """Search YouTube across multiple languages by parsing ytInitialData JSON."""
    query_order = [lang for lang in ("EN", "RU", "JA", "ZH", "DE", "KO") if lang in expanded_queries][:3]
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

            videos = _walk_video_renderers(data)
            added = 0
            for v in videos:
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


async def enrich_youtube_transcript(
    client: httpx.AsyncClient,
    candidate: RawCandidate,
) -> RawCandidate:
    """Attempt to extract real captions/timestamps directly from YouTube watch page."""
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
            # Build concise excerpt and 3 evenly-spaced timestamp markers
            excerpt = " ".join(txt for _, txt in segments[:18])
            if len(excerpt) > 360:
                excerpt = excerpt[:359].rsplit(" ", 1)[0] + "…"
            candidate.snippet = excerpt

            picks = [segments[0]]
            if len(segments) >= 6:
                picks.append(segments[len(segments) // 3])
                picks.append(segments[(2 * len(segments)) // 3])
            timestamps = [f"{_fmt_time(st)} — {tx[:44]}" for st, tx in picks]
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


def _extract_yt_initial_data(html: str) -> dict | None:
    patterns = [
        r"var ytInitialData\s*=\s*(\{.*?\});\s*</script>",
        r'window\["ytInitialData"\]\s*=\s*(\{.*?\});',
    ]
    for pat in patterns:
        m = re.search(pat, html, re.S)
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
