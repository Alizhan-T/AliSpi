"""Lightweight async web page content extractor."""

from __future__ import annotations

import asyncio
import ipaddress
import json
import re
import urllib.parse
import httpx
from bs4 import BeautifulSoup

from .browser import clean_result_url, normalize_video_url
from ..relevance import coverage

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


_DIRECT_MEDIA_RE = re.compile(r"\.(?:mp4|m3u8|webm)(?:[?#].*)?$", re.I)
_PREVIEW_HINT_RE = re.compile(r"(preview|thumb|thumbnail|teaser|trailer|sprite|banner|poster|ads?/)", re.I)
_VIDEO_SUBPAGE_RE = re.compile(r"/(?:videos?|watch|movies?|clips?|play|view|v)(?:/|-|\?|$)", re.I)
_LISTING_PATH_RE = re.compile(r"/(?:models?|categories|category|tags?|search|channels?|actors?|page)(?:/|-|\?|$)", re.I)


def _is_private_host(host: str) -> bool:
    if host == "localhost" or host.endswith((".localhost", ".local", ".internal")):
        return True
    try:
        return not ipaddress.ip_address(host).is_global
    except ValueError:
        return False


async def refuse_local(request: httpx.Request) -> None:
    """Request hook, called for redirects too: a web page must not make us open the router or a service on this computer.

    Only GET is checked, because everything pages ask for is a GET and the user's own local model is called with POST.
    """
    if request.method == "GET" and _is_private_host(request.url.host):
        raise httpx.ConnectError("Local addresses are not opened", request=request)


def _is_direct_media(url: str) -> bool:
    try:
        parsed = urllib.parse.urlparse(url)
    except Exception:
        return False
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        return False
    if _is_private_host(parsed.hostname):
        return False  # a web page must not make us call services on this computer or network
    if _PREVIEW_HINT_RE.search(url):
        return False
    return bool(_DIRECT_MEDIA_RE.search(parsed.path))


def _extract_html5_streams(soup: BeautifulSoup, base: str) -> list[str]:
    """Extract standard HTML5 <video>/<source>, og:video, and schema.org VideoObject media URLs."""
    streams: list[str] = []
    seen: set[str] = set()

    def _add(raw: str) -> None:
        raw = (raw or "").strip()
        if not raw or raw.startswith(("blob:", "data:", "javascript:")):
            return
        resolved = urllib.parse.urljoin(base, raw)
        if resolved in seen:
            return
        if _is_direct_media(resolved) or normalize_video_url(resolved):
            seen.add(resolved)
            streams.append(resolved)

    # 1. HTML5 <video> and <source> (skip grid pages with 4+ hover-preview <video> elements)
    video_els = soup.find_all("video")
    if len(video_els) < 4:
        for vid_el in video_els:
            cls = " ".join(vid_el.get("class") or [])
            if _PREVIEW_HINT_RE.search(cls):
                continue
            if vid_el.get("src"):
                _add(str(vid_el["src"]))
            for src_el in vid_el.find_all("source"):
                if src_el.get("src"):
                    _add(str(src_el["src"]))

    # 2. OpenGraph og:video tags
    for prop in ("og:video:secure_url", "og:video:url", "og:video"):
        for meta in soup.find_all("meta", attrs={"property": prop}):
            if meta.get("content"):
                _add(str(meta["content"]))

    # 3. schema.org VideoObject JSON-LD (contentUrl / embedUrl)
    for script in soup.find_all("script", attrs={"type": "application/ld+json"}):
        text = (script.string or script.get_text() or "").strip()
        if not text or ("VideoObject" not in text and "contentUrl" not in text):
            continue
        try:
            data = json.loads(text)
        except Exception:
            continue
        stack = data if isinstance(data, list) else [data]
        while stack:
            node = stack.pop()
            if isinstance(node, dict):
                if node.get("contentUrl") and isinstance(node["contentUrl"], str):
                    _add(node["contentUrl"])
                if node.get("embedUrl") and isinstance(node["embedUrl"], str):
                    _add(node["embedUrl"])
                for v in node.values():
                    if isinstance(v, (dict, list)):
                        stack.append(v)
            elif isinstance(node, list):
                stack.extend(node)

    # 4. Inline player direct .mp4 / .m3u8 URLs inside page scripts (standard HTML5 players)
    if not streams:
        for script in soup.find_all("script"):
            if script.get("src"):
                continue
            body = script.string or ""
            if ".mp4" not in body and ".m3u8" not in body:
                continue
            for m in re.findall(r"https?://[^\s'\"<>\\]+?\.(?:mp4|m3u8)(?:\?[^\s'\"<>\\]*)?", body, re.I):
                _add(m.replace("\\/", "/"))
                if len(streams) >= 3:
                    break
            if len(streams) >= 3:
                break

    return streams


async def silent_hosts(client: httpx.AsyncClient, hosts: set[str]) -> set[str]:
    """Hosts that cannot be reached from this network at all. Any answer, even an error page, counts as reachable."""
    limit = asyncio.Semaphore(12)

    async def _check(host: str) -> str | None:
        async with limit:
            try:
                async with client.stream(
                    "GET", f"https://{host}/", headers=DEFAULT_HEADERS, follow_redirects=False, timeout=httpx.Timeout(6, connect=5)
                ):
                    return None
            except httpx.TransportError:
                return host

    return {host for host in await asyncio.gather(*(_check(h) for h in hosts)) if host}


async def _fetch_html(client: httpx.AsyncClient, url: str) -> tuple[str, str]:
    try:
        resp = await client.get(
            url,
            headers=DEFAULT_HEADERS,
            follow_redirects=True,
            timeout=httpx.Timeout(4.5, connect=2.5),
        )
        if resp.status_code >= 400:
            return "", ""
        ctype = resp.headers.get("content-type", "").lower()
        if "text/html" not in ctype and "application/xhtml" not in ctype:
            return "", ""
        return str(resp.url), resp.text[:450_000]
    except Exception:
        return "", ""


def _match_score(queries: list[str], title: str, url: str) -> float:
    if not queries:
        return 1.0
    slug = re.sub(r"[^0-9a-zA-Zа-яА-ЯёЁ]+", " ", urllib.parse.unquote(url))
    return max(max(coverage(q, title), 0.85 * coverage(q, f"{title} {slug}")) for q in queries)


async def fetch_page_videos(
    client: httpx.AsyncClient,
    url: str,
    limit: int = 3,
    queries: list[str] | None = None,
) -> list[tuple[str, str, str]]:
    """Fetch a webpage and extract query-relevant video links (HTML5 streams, VideoObject, iframes, or yt-dlp URLs).

    Returns a list of (video_url, title, referer_url) ranked by relevance to queries.
    """
    base, html = await _fetch_html(client, url)
    if not html:
        return []

    soup = BeautifulSoup(html, "html.parser")
    page_title = re.sub(r"\s+", " ", (soup.title.get_text(" ", strip=True) if soup.title else "")).strip()
    base_host = (urllib.parse.urlparse(base).hostname or "").lower().removeprefix("www.")
    q_list = [q for q in (queries or []) if q.strip()]

    # Remove navigation/header/footer/sidebar blocks before scanning links so we don't grab "Popular today" noise
    content_soup = BeautifulSoup(html, "html.parser")
    for chrome in content_soup(["header", "nav", "footer", "aside"]):
        chrome.decompose()
    main_area = content_soup.find("main") or content_soup.find("article") or content_soup.body or content_soup

    scored_direct: list[tuple[float, str, str, str]] = []
    seen: set[str] = set()

    # Collect yt-dlp anchor links and same-host video subpages from main content first
    subpages: list[tuple[float, str, str]] = []
    seen_sub: set[str] = {base.rstrip("/")}
    for link in main_area.find_all("a", href=True):
        href = str(link.get("href") or "").strip()
        if not href or href.startswith(("#", "javascript:", "mailto:")):
            continue
        resolved = urllib.parse.urljoin(base, href)
        clean = clean_result_url(resolved)
        if not clean:
            continue
        raw_title = (
            str(link.get("title") or "").strip()
            or str(link.get("aria-label") or "").strip()
            or link.get_text(" ", strip=True)
        )
        title = re.sub(r"\s+", " ", raw_title).strip()
        if len(title) < 4:
            img = link.find("img")
            if img and img.get("alt"):
                title = re.sub(r"\s+", " ", str(img["alt"])).strip()
        if len(title) < 4:
            slug_part = urllib.parse.unquote(urllib.parse.urlparse(clean).path.rstrip("/").split("/")[-1])
            slug_title = re.sub(r"[-_+]+", " ", slug_part).strip()
            title = slug_title if len(slug_title) >= 4 else (page_title or clean)
        rel = _match_score(q_list, title, clean)

        vid = normalize_video_url(clean)
        if vid and vid not in seen:
            seen.add(vid)
            scored_direct.append((rel, vid, title[:140], base))
            continue

        if clean.rstrip("/") not in seen_sub:
            p = urllib.parse.urlparse(clean)
            lhost = (p.hostname or "").lower().removeprefix("www.")
            if lhost == base_host and len(p.path) > 6 and _VIDEO_SUBPAGE_RE.search(p.path):
                if not any(tok in p.path.lower() for tok in ("/categories", "/tags", "/models", "/search", "/page/")):
                    seen_sub.add(clean.rstrip("/"))
                    subpages.append((rel, clean, title[:140]))

    # Is this page itself a single video page (not a listing of many videos or hover previews)?
    is_listing = (
        (len(scored_direct) + len(subpages)) >= 4
        or len(soup.find_all("video")) >= 4
        or bool(_LISTING_PATH_RE.search(urllib.parse.urlparse(base).path))
    )
    if not is_listing:
        page_rel = _match_score(q_list, page_title, base)
        for stream in _extract_html5_streams(soup, base):
            if stream not in seen:
                seen.add(stream)
                scored_direct.append((page_rel + 0.1, stream, page_title or stream, base))
        for frame in soup.find_all("iframe"):
            src = str(frame.get("src") or frame.get("data-src") or "").strip()
            if not src:
                continue
            resolved = urllib.parse.urljoin(base, src)
            vid = normalize_video_url(resolved)
            if vid and vid not in seen:
                seen.add(vid)
                scored_direct.append((page_rel + 0.05, vid, page_title or vid, base))

    # Rank direct video matches by relevance to query (keep best first, without dropping everything on translit/synonyms)
    scored_direct.sort(key=lambda item: item[0], reverse=True)
    found: list[tuple[str, str, str]] = [(v, t, ref) for _, v, t, ref in scored_direct[:limit]]

    # If still short, inspect the MOST RELEVANT same-host video subpages for HTML5 streams
    if len(found) < limit and subpages:
        subpages.sort(key=lambda item: item[0], reverse=True)
        sub_cap = min(len(subpages), max(4, limit - len(found) + 2), 8)
        sub_pages_html = await asyncio.gather(*(_fetch_html(client, su) for _, su, _ in subpages[:sub_cap]))
        for (rel, sub_url, sub_title), (sub_base, sub_html) in zip(subpages[:sub_cap], sub_pages_html):
            if not sub_html:
                continue
            sub_soup = BeautifulSoup(sub_html, "html.parser")
            stitle = re.sub(r"\s+", " ", (sub_soup.title.get_text(" ", strip=True) if sub_soup.title else "")).strip() or sub_title
            for stream in _extract_html5_streams(sub_soup, sub_base):
                if stream not in seen:
                    seen.add(stream)
                    found.append((stream, stitle[:140], sub_base))
                    break
            if len(found) >= limit:
                break

    return found
