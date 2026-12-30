"""Browser Mode: drives the real browsers installed on this Mac (visible windows) and collects a small set of results.

Every browser runs with its own AliSpi profile, so personal tabs, cookies and passwords are never touched.
CAPTCHAs and consent screens are never bypassed: the crawl pauses and lets the user complete them in the window.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import re
import sys
import urllib.parse
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from bs4 import BeautifulSoup

from ..config import RuntimeConfig
from ..models import RawCandidate
from ..relevance import SHORTS, clip_penalty, coverage, detect_lang
from ..safety import has_adult_intent, is_safe_candidate

Log = Callable[[str, str], Awaitable[None]]  # (russian, english)
Emit = Callable[[dict[str, Any]], Awaitable[None]]


async def _ignore(_event: dict[str, Any]) -> None:
    return None

MAX_PAGE_CHARS = 8000
HUMAN_WAIT_SECONDS = 90

# Chromium-family browsers only: Safari and stock Firefox cannot be driven this way.
_APPS = {
    "chrome": ("Google Chrome", "Google Chrome"),
    "yandex": ("Yandex", "Yandex"),
    "edge": ("Microsoft Edge", "Microsoft Edge"),
    "brave": ("Brave Browser", "Brave Browser"),
    "opera": ("Opera", "Opera"),
    "vivaldi": ("Vivaldi", "Vivaldi"),
}
_LINUX_BINARIES = {"chrome": "/usr/bin/google-chrome", "edge": "/usr/bin/microsoft-edge"}


@dataclass(frozen=True)
class SearchEngine:
    name: str
    url: str
    safe_param: str
    link_selector: str
    browsers: tuple[str, ...]  # preferred browsers, best first
    safe_off_param: str = ""


ENGINES: tuple[SearchEngine, ...] = (
    SearchEngine("Google", "https://www.google.com/search?q={q}&hl={hl}", "&safe=active", "#search a:has(h3), #rso a:has(h3)", ("chrome",), "&safe=off"),
    SearchEngine(
        "Yandex",
        "https://yandex.kz/search/?text={q}",
        "&family=yes",
        "li.serp-item a.OrganicTitle-Link, li.serp-item h2 a",
        ("yandex",),
        "&fyandex=0",
    ),
    SearchEngine("Bing", "https://www.bing.com/search?q={q}", "&adlt=strict", "li.b_algo h2 a", ("edge",), "&adlt=off"),
    SearchEngine(
        "DuckDuckGo",
        "https://duckduckgo.com/?q={q}",
        "&kp=1",
        'a[data-testid="result-title-a"]',
        ("brave", "opera", "vivaldi"),
        "&kp=-2",
    ),
)
YOUTUBE = SearchEngine(
    "YouTube", "https://www.youtube.com/results?search_query={q}&hl={hl}", "", "ytd-video-renderer a#video-title", ("chrome",)
)

_VIDEO_PATTERNS = (
    re.compile(r"^https?://(?:www\.|m\.)?youtube(?:-nocookie)?\.com/(?:watch\?(?:.*&)?v=|embed/|shorts/)([\w-]{11})"),
    re.compile(r"^https?://youtu\.be/([\w-]{11})"),
)
_OTHER_VIDEO = re.compile(
    r"^https?://(?:www\.|player\.|m\.)?(?:vimeo\.com/(?:video/)?\d+|rutube\.ru/(?:video|play/embed)/\w+|"
    r"bilibili\.com/video/\w+|dailymotion\.com/(?:embed/)?video/\w+|vk(?:video)?\.(?:com|ru)/video-?\d+_\d+)"
)
_GITHUB_REPO = re.compile(r"^https://github\.com/([\w.-]+/[\w.-]+)/?$")
_ENGINE_HOSTS = re.compile(r"(^|\.)(google\.[a-z.]+|yandex\.[a-z.]+|ya\.ru|bing\.com|duckduckgo\.com)$")
_HUMAN_CHECK_URL = re.compile(r"/sorry/|showcaptcha|consent\.(google|youtube)\.", re.I)


def find_browsers() -> dict[str, str]:
    """Return installed Chromium-family browsers as {key: executable path}."""
    found: dict[str, str] = {}
    if sys.platform == "darwin":
        for key, (app, binary) in _APPS.items():
            for root in (Path("/Applications"), Path.home() / "Applications"):
                exe = root / f"{app}.app" / "Contents" / "MacOS" / binary
                if exe.exists():
                    found[key] = str(exe)
                    break
    else:
        found = {k: p for k, p in _LINUX_BINARIES.items() if Path(p).exists()}
    return found


_NON_VIDEO_HOSTS: frozenset[str] = frozenset({
    "localhost", "127.0.0.1", "reddit.com", "bbc.com", "bbc.co.uk", "cnn.com",
    "nytimes.com", "theguardian.com", "reuters.com", "forbes.com", "bloomberg.com",
    "washingtonpost.com", "twitter.com", "x.com", "facebook.com", "linkedin.com",
    "medium.com", "substack.com", "pinterest.com", "github.com", "wikipedia.org",
    "habr.com", "stackoverflow.com",
})
_YTDLP_SKIP_NAMES = (
    "search", "user", "channel", "playlist", "feed", "tag",
    "category", "list", "profile", "album", "series", "tab",
)
_YTDLP_TOK_RE = re.compile(r"[a-z][a-z0-9]{2,}", re.I)
_YTDLP_DOM_RE = re.compile(r"([a-z][a-z0-9-]{2,})(?:\\d\*|\\d\+|\[0-9\]\*|\?)?\\\.", re.I)
_ytdlp_index: dict[str, list[Any]] | None = None


def _get_ytdlp_index() -> dict[str, list[Any]]:
    global _ytdlp_index
    if _ytdlp_index is not None:
        return _ytdlp_index
    idx: dict[str, list[Any]] = {}
    try:
        from yt_dlp.extractor import gen_extractors

        for ie in gen_extractors():
            low_name = ie.IE_NAME.lower()
            if low_name == "generic" or any(tok in low_name for tok in _YTDLP_SKIP_NAMES):
                continue
            if ":" in low_name and not low_name.endswith((":vod", ":video", ":clip")):
                continue
            raw_valid = getattr(ie, "_VALID_URL", "")
            if isinstance(raw_valid, (list, tuple)):
                raw_valid = " ".join(str(x) for x in raw_valid)
            elif not isinstance(raw_valid, str):
                raw_valid = ""
            labels = set(_YTDLP_TOK_RE.findall(low_name))
            for m in _YTDLP_DOM_RE.findall(raw_valid.lower()):
                labels.add(m.replace("-", ""))
            for lb in labels:
                idx.setdefault(lb, []).append(ie)
    except Exception:
        idx = {}
    _ytdlp_index = idx
    return _ytdlp_index


# yt-dlp also supports news sites and music services, so the address itself must look like a video page
_VIDEO_PATH_RE = re.compile(r"/(?:videos?|watch|clips?|embed|movies?|reels?|shorts|talks|view_video|player|v)(?:[/._?=-]|\d|$)", re.I)
_VIDEO_HOST_RE = re.compile(r"video|tube|vid(?:s|eos?)?\.", re.I)
_AUDIO_HOSTS = ("soundcloud.com", "spotify.com", "bandcamp.com", "mixcloud.com", "podcasts.apple.com", "music.youtube.com")


def warm_up_video_sites() -> None:
    """Loading the list of supported sites takes seconds, so do it before the first search."""
    _get_ytdlp_index()


def _has_ytdlp_video_extractor(url: str) -> bool:
    try:
        parsed = urllib.parse.urlparse(url)
    except Exception:
        return False
    if parsed.scheme not in ("http", "https"):
        return False
    host = (parsed.hostname or "").lower().removeprefix("www.")
    if not host or _ENGINE_HOSTS.search(host):
        return False
    if any(host == h or host.endswith("." + h) for h in _NON_VIDEO_HOSTS):
        return False
    if parsed.path in ("", "/") and not parsed.query:
        return False
    if any(host == h or host.endswith("." + h) for h in _AUDIO_HOSTS):
        return False
    if not (_VIDEO_PATH_RE.search(parsed.path) or _VIDEO_HOST_RE.search(host)):
        return False
    index = _get_ytdlp_index()
    if not index:
        return False
    seen: set[int] = set()
    for part in host.split(".")[:-1]:
        clean = part.replace("-", "")
        if len(clean) < 3:
            continue
        for key in (clean, re.sub(r"\d+$", "", clean)):
            for ie in index.get(key, ()):
                oid = id(ie)
                if oid not in seen:
                    seen.add(oid)
                    if ie.suitable(url):
                        return True
    return False


def normalize_video_url(url: str) -> str | None:
    """Return a canonical video URL for known or yt-dlp-supported video hosts, otherwise None."""
    for pattern in _VIDEO_PATTERNS:
        match = pattern.match(url)
        if match:
            return f"https://www.youtube.com/watch?v={match.group(1)}"
    if _OTHER_VIDEO.match(url):
        return url
    return url if _has_ytdlp_video_extractor(url) else None


def clean_result_url(href: str) -> str | None:
    """Unwrap search-engine redirects; drop ads and the engines' own pages."""
    try:
        parsed = urllib.parse.urlparse(href)
        params = urllib.parse.parse_qs(parsed.query)
        host = (parsed.hostname or "").lower()
        if "google." in host and parsed.path == "/url":
            href = (params.get("q") or params.get("url") or [""])[0]
        elif host.endswith("duckduckgo.com") and "uddg" in params:
            href = params["uddg"][0]
        elif host.endswith("bing.com") and parsed.path.startswith("/ck/"):
            token = (params.get("u") or [""])[0].removeprefix("a1")
            href = base64.urlsafe_b64decode(token + "=" * (-len(token) % 4)).decode("utf-8")
        parsed = urllib.parse.urlparse(href)
        host = (parsed.hostname or "").lower()
    except (ValueError, UnicodeDecodeError):
        return None
    if parsed.scheme not in ("http", "https") or not host or _ENGINE_HOSTS.search(host):
        return None
    return urllib.parse.urldefrag(href)[0]


def extract_page(html: str, max_chars: int = MAX_PAGE_CHARS, base_url: str = "") -> tuple[str, list[tuple[str, str]]]:
    """Return (readable text, videos) from rendered HTML.

    Each video is (url, link text); the text is empty for players embedded in the page itself.
    """
    soup = BeautifulSoup(html, "html.parser")
    videos: list[tuple[str, str]] = []
    known: set[str] = set()
    for frame in soup.find_all("iframe"):
        src = str(frame.get("src") or frame.get("data-src") or "")
        video = normalize_video_url("https:" + src if src.startswith("//") else src)
        if video and video not in known:
            known.add(video)
            videos.append((video, ""))

    if len(videos) < 20:
        for link in soup.find_all("a", href=True):
            href = str(link.get("href") or "").strip()
            if not href or href.startswith(("#", "javascript:", "mailto:")):
                continue
            resolved = urllib.parse.urljoin(base_url, href) if base_url else ("https:" + href if href.startswith("//") else href)
            clean = clean_result_url(resolved)
            if not clean:
                continue
            video = normalize_video_url(clean)
            text = re.sub(r"\s+", " ", str(link.get("title") or link.get_text(" ", strip=True))).strip()
            if video and text and video not in known:
                known.add(video)
                videos.append((video, text[:140]))
                if len(videos) >= 20:
                    break

    for tag in soup(["script", "style", "noscript", "header", "footer", "nav", "aside", "svg", "form"]):
        tag.decompose()
    root = soup.find("article") or soup.find("main") or soup.body or soup
    blocks: list[str] = []
    seen: set[str] = set()
    total = 0
    for el in root.find_all(["h1", "h2", "h3", "p", "li", "pre"]):
        text = re.sub(r"\s+", " ", el.get_text(" ", strip=True)).strip()
        heading = el.name in ("h1", "h2", "h3")
        if text in seen or len(text) < (3 if heading else 35):
            continue
        seen.add(text)
        blocks.append(f"### {text}" if heading else text)
        total += len(text)
        if total >= max_chars:
            break
    return "\n\n".join(blocks)[:max_chars], videos


def _candidate(url: str, title: str, engine: str, duration: str = "") -> RawCandidate:
    host = (urllib.parse.urlparse(url).hostname or "web").removeprefix("www.")
    base: dict[str, Any] = {"lang": detect_lang(title), "source": host, "title": title, "snippet": title}
    digest = hashlib.md5(url.encode()).hexdigest()[:8]
    video = normalize_video_url(url)
    if video:
        extra: dict[str, Any] = {"channel": host, "tags": [engine]}
        yt = re.search(r"youtube\.com/watch\?v=([\w-]{11})", video)
        if yt:
            extra["video_id"] = yt.group(1)
            base["source"] = "youtube.com"
        duration = SHORTS if "/shorts/" in url else duration  # the canonical address no longer shows it
        if duration:
            extra["duration"] = duration
        return RawCandidate(
            id=f"bv-{digest}", type="video", url=video, meta=f"{engine} · {duration or 'video'}", extra=extra, **base
        )
    repo = _GITHUB_REPO.match(url)
    if repo:
        extra = {"full_name": repo.group(1), "code": f"git clone https://github.com/{repo.group(1)}.git"}
        return RawCandidate(id=f"br-{digest}", type="github", url=url, meta=engine, extra=extra, **base)
    return RawCandidate(id=f"br-{digest}", type="article", url=url, meta=engine, extra={"tags": [engine]}, **base)


# [address, title, video length]; the length is the badge on a YouTube thumbnail and is empty elsewhere
_READ_ROWS = """els => els.slice(0, 25).map(a => {
    const thumbnail = a.closest('ytd-video-renderer')?.querySelector('ytd-thumbnail');
    const length = (thumbnail?.innerText || '').match(/\\d+(:\\d\\d){1,2}/);
    return [a.href, (a.querySelector('h3') || a).innerText, length ? length[0] : ''];
})"""

AGE_GATE_JS = (Path(__file__).parents[1] / "age_gate.js").read_text(encoding="utf-8")

_session_lock = asyncio.Lock()


class BrowserSession:
    """Opens installed browsers, searches in each engine, then reads a few result pages."""

    def __init__(self, cfg: RuntimeConfig, log: Log, emit: Emit = _ignore, headless: bool = False) -> None:
        self.cfg = cfg
        self.log = log
        self.emit = emit
        self.headless = headless
        self._query = ""
        self.confirm_age = False  # the user is an adult and lets AliSpi say so on pages that ask
        self.skipped_engines: list[str] = []
        self.embedded_videos: list[RawCandidate] = []
        self._playwright: Any = None
        self._contexts: dict[str, Any] = {}
        self._page_locks: dict[str, asyncio.Lock] = {}
        self._origin: dict[str, str] = {}  # candidate id -> browser that found it

    async def __aenter__(self) -> BrowserSession:
        await _session_lock.acquire()
        try:
            await self._open()
        except BaseException:
            await self._close()
            raise
        return self

    async def __aexit__(self, *_exc: object) -> None:
        await self._close()

    async def _open(self) -> None:
        try:
            from playwright.async_api import async_playwright
        except ImportError as exc:
            raise RuntimeError("Playwright не установлен: backend/.venv/bin/pip install -r backend/requirements.txt") from exc
        installed = find_browsers()
        if not installed:
            raise RuntimeError("Не найден ни один поддерживаемый браузер (Chrome, Яндекс, Edge, Brave, Opera, Vivaldi).")
        self._playwright = await async_playwright().start()
        profiles = Path(self.cfg.browser_profile_dir).expanduser()
        wanted = {next((b for b in e.browsers if b in installed), "") for e in (*ENGINES, YOUTUBE)} - {""}
        for key in [k for k in installed if k in wanted] or list(installed)[:1]:
            name = _APPS[key][0]
            try:
                (profiles / key).mkdir(parents=True, exist_ok=True)
                self._contexts[key] = await self._playwright.chromium.launch_persistent_context(
                    str(profiles / key),
                    executable_path=installed[key],
                    headless=self.headless,
                    no_viewport=True,
                    accept_downloads=False,
                    timeout=25_000,
                )
                self._page_locks[key] = asyncio.Lock()
                await self.log(f"Открыл браузер: {name}", f"Opened browser: {name}")
            except Exception as exc:
                reason = str(exc).splitlines()[0][:120]
                await self.log(f"{name} не запустился: {reason}", f"{name} failed to start: {reason}")
        if not self._contexts:
            raise RuntimeError("Не удалось открыть ни один браузер.")

    async def _close(self) -> None:
        try:
            for ctx in self._contexts.values():
                try:
                    await ctx.close()
                except Exception:
                    pass
            self._contexts.clear()
            if self._playwright:
                await self._playwright.stop()
                self._playwright = None
        finally:
            _session_lock.release()

    def _browser_for(self, engine: SearchEngine) -> str:
        return next((b for b in engine.browsers if b in self._contexts), next(iter(self._contexts)))

    async def discover(
        self,
        query: str,
        max_pages: int,
        max_videos: int,
        on_progress: Callable[[int, int], Awaitable[None]] | None = None,
    ) -> list[RawCandidate]:
        """Search every engine and return a small interleaved list of pages and videos."""
        self._query = query
        skip_youtube = has_adult_intent(query)
        engines = (list(ENGINES) if max_pages else []) + ([YOUTUBE] if (max_videos and not skip_youtube) else [])
        finished = 0

        async def _tracked(engine: SearchEngine) -> list[RawCandidate]:
            nonlocal finished
            found = await self._search(engine, query)
            finished += 1
            if not found:
                self.skipped_engines.append(engine.name)
            if on_progress:
                await on_progress(finished, len(engines))
            return found

        if on_progress:
            await on_progress(0, len(engines))
        batches = await asyncio.gather(*(_tracked(engine) for engine in engines))

        # Trust the engines' order, then lift results that several engines agree on or whose title fits the query
        allowed = {detect_lang(query), "EN"}
        merged: dict[str, tuple[float, RawCandidate]] = {}
        for batch in batches:
            for rank, cand in enumerate(batch):
                if detect_lang(cand.title) not in allowed:
                    continue
                key = cand.url.rstrip("/")
                points = 1 / (rank + 2)
                if key in merged:
                    merged[key] = (merged[key][0] + points, merged[key][1])
                else:
                    merged[key] = (points + 0.5 * coverage(query, cand.title) - clip_penalty(cand, [query]), cand)
        ranked = [cand for _, cand in sorted(merged.values(), key=lambda pair: pair[0], reverse=True)]

        out: list[RawCandidate] = []
        seen: set[str] = set()
        pages = videos = 0
        for cand in ranked:
            key = cand.url.rstrip("/")
            is_video = cand.type == "video"
            if key in seen or (videos >= max_videos if is_video else pages >= max_pages):
                continue
            if not self._is_safe(cand):
                continue
            seen.add(key)
            out.append(cand)
            videos += is_video
            pages += not is_video
        return out

    def _is_safe(self, cand: RawCandidate) -> bool:
        return is_safe_candidate(
            cand.url,
            cand.title,
            cand.snippet,
            extra_blocked_domains=set(self.cfg.blocked_domains),
            safe_search=self.cfg.safe_search,
        )

    async def _search(self, engine: SearchEngine, query: str) -> list[RawCandidate]:
        key = self._browser_for(engine)
        url = engine.url.format(q=urllib.parse.quote_plus(query), hl=detect_lang(query).lower())
        if self.cfg.safe_search != "off":
            url += engine.safe_param
        elif engine.safe_off_param:
            url += engine.safe_off_param
        try:
            async with self._page_locks[key]:
                await self.log(f"Ищу в {engine.name} ({_APPS[key][0]})", f"Searching {engine.name} ({_APPS[key][0]})")
                page = await self._contexts[key].new_page()
                try:
                    await page.goto(url, wait_until="domcontentloaded", timeout=20_000)
                    if not await self._wait_for_results(page, engine):
                        await self.log(f"{engine.name}: результатов нет, пропускаю", f"{engine.name}: no results, skipping")
                        return []
                    rows = await page.eval_on_selector_all(
                        engine.link_selector,
                        _READ_ROWS,
                    )
                finally:
                    await page.close()
        except Exception as exc:
            reason = str(exc).splitlines()[0][:120] if str(exc) else type(exc).__name__
            await self.log(f"{engine.name}: ошибка — {reason}", f"{engine.name}: error — {reason}")
            return []

        out: list[RawCandidate] = []
        for href, raw_title, duration in rows:
            clean = clean_result_url(href)
            title = re.sub(r"\s+", " ", raw_title or "").strip()
            if clean and title:
                cand = _candidate(clean, title, engine.name, duration)
                self._origin.setdefault(cand.id, key)
                out.append(cand)
        return out

    async def _wait_for_results(self, page: Any, engine: SearchEngine) -> bool:
        """Wait for results. If the site wants a human check, leave it to the user and wait."""
        human_check = False
        loop = asyncio.get_running_loop()
        deadline = loop.time() + 10
        try:
            while loop.time() < deadline:
                if await page.query_selector(engine.link_selector):
                    return True
                if _HUMAN_CHECK_URL.search(page.url) and not human_check:
                    human_check = True
                    deadline = loop.time() + HUMAN_WAIT_SECONDS
                    await page.bring_to_front()
                    await self.emit({
                        "event": "human_check",
                        "engine": engine.name,
                        "browser": _APPS[self._browser_for(engine)][0],
                        "seconds": HUMAN_WAIT_SECONDS,
                    })
                    await self.log(
                        f"{engine.name} просит проверку: пройди её в окне браузера, жду {HUMAN_WAIT_SECONDS} с",
                        f"{engine.name} needs a human check: complete it in the browser window ({HUMAN_WAIT_SECONDS}s)",
                    )
                await asyncio.sleep(0.4)
            return False
        finally:
            if human_check:
                await self.emit({"event": "human_check_done", "engine": engine.name})

    async def read(self, cand: RawCandidate) -> RawCandidate:
        """Open a result page in the browser that found it and keep its text and embedded videos."""
        key = self._origin.get(cand.id) or next(iter(self._contexts))
        try:
            async with self._page_locks[key]:
                page = await self._contexts[key].new_page()
                try:
                    await page.goto(cand.url, wait_until="domcontentloaded", timeout=20_000)
                    await page.wait_for_timeout(1200)
                    if self.confirm_age and await page.evaluate(AGE_GATE_JS):
                        await page.wait_for_timeout(1500)  # the page may reload or fade the question out
                        await page.wait_for_load_state("domcontentloaded")
                    await page.mouse.wheel(0, 1600)  # trigger lazy-loaded content
                    await page.wait_for_timeout(600)
                    html = await page.content()
                finally:
                    await page.close()
        except Exception as exc:
            reason = str(exc).splitlines()[0][:100] if str(exc) else type(exc).__name__
            await self.log(f"Не открылась {cand.source}: {reason}", f"Could not open {cand.source}: {reason}")
            return cand

        text, videos = await asyncio.to_thread(extract_page, html, MAX_PAGE_CHARS, cand.url)
        if text:
            plain = re.sub(r"\s+", " ", text.replace("### ", "")).strip()
            cand.snippet = plain if len(plain) <= 580 else plain[:579].rsplit(" ", 1)[0] + "…"
            cand.lang = detect_lang(plain[:400])
            cand.extra["page_text"] = text
        for url, link_text in videos:
            # Players belong to the page; links may lead anywhere, so their own text must match the query
            if link_text and coverage(self._query, link_text) < 0.5:
                continue
            video = _candidate(url, link_text or cand.title, cand.source)
            if self._is_safe(video):
                self.embedded_videos.append(video)
        return cand
