"""How the spider goes deeper: the next pages of an article, links on the subject, and knowing when it is enough."""

from __future__ import annotations

import asyncio
import re
import time
import urllib.parse
import urllib.robotparser
from collections import Counter
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field

import httpx
from bs4 import BeautifulSoup

from .relevance import _FILLER, _stem, coverage, detect_lang
from .sources.fetcher import DEFAULT_HEADERS

MAX_PARTS = 5  # pages of one article
MAX_PAGES = 18  # pages opened by links in one search
MAX_DEPTH = 3
MAX_PER_SITE = 3
MAX_SECONDS = 75
AT_ONCE = 3
LITTLE_NEW = 0.25  # a page that adds less than this share of new terms is not worth its time
PAUSE = 1.0  # seconds between requests to one site

_TAIL = r"(?:[?&](?:page|p|pg|paged|pagen_1|part|start_page)={n}|/(?:page|p|part|str|стр)?[-/]?{n}|[-_](?:page|p|part)?[-_]?{n}(?=\.\w{{2,5}}$|$))"
_PAGER = re.compile(r"pag(?:er|ing|inat|es\b|e-num|enav)|nav-?links|post-page|страниц", re.I)
_NOT_READING = re.compile(
    r"/(?:tags?|categor\w+|authors?|users?|profile|login|signin|signup|register|account|search|cart|shop|share|feed|privacy|terms|about|contacts?|help|subscribe)(?:/|$|\?)"
    r"|e-?books?\b|newsletter|\.(?:pdf|zip|rar|docx?|xlsx?|pptx?|jpe?g|png|gif|webp|mp4|mp3|exe|dmg|apk)$",
    re.I,
)
_OFFER = re.compile(r"\b(?:e-?book|newsletter|subscri|sign up|log ?in|buy|shop|discount|free trial|download)|подпис|купит|скидк|заказат|регистрац|войти|скачать", re.I)
_CHROME = ("script", "style", "noscript", "header", "footer", "nav", "aside", "form")
_COMMON = frozenset(
    "также можно который которые которая которое которых этого этом этой такие таких такой быть были было была будет может могут более менее только если когда чтобы после между "
    "через очень другие других каждый является являются время год года году лет часть example because which their there these those where while would could should other "
    "than then them they have been were also more most some such into over only your does what when between during about after before being first using used many make made".split()
)


@dataclass
class Link:
    url: str
    text: str
    value: float
    depth: int = 1
    parent: str = ""


@dataclass
class Page:
    url: str
    html: str
    links: list[Link] = field(default_factory=list)


def same_page(url: str) -> str:
    """One spelling for addresses that lead to the same page: %D0… and Cyrillic, www, a trailing slash, #section."""
    parts = urllib.parse.urlsplit(url)
    query = f"?{parts.query}" if parts.query else ""
    return urllib.parse.unquote(f"{(parts.hostname or '').removeprefix('www.')}{parts.path.rstrip('/')}{query}")


def next_part(html: str, first: str, number: int) -> str:
    """The address of page `number` of the article that starts at `first`.

    The address has to be the first one plus the number: a plain "next" link on a blog leads to another article.
    """
    base = same_page(first)
    host = (urllib.parse.urlsplit(first).hostname or "").removeprefix("www.")
    tail = re.compile(_TAIL.format(n=number), re.I)
    soup = BeautifulSoup(html, "html.parser")
    for link in soup.find_all(["a", "link"], href=True):
        address = urllib.parse.urljoin(first, str(link["href"])).split("#", 1)[0]
        if not address.startswith("http") or (urllib.parse.urlsplit(address).hostname or "").removeprefix("www.") != host:
            continue
        plain = same_page(address)
        for mark in tail.finditer(plain):
            rest = plain[: mark.start()] + plain[mark.end() :]
            if rest.rstrip("/?&").replace("?", "&") != base.rstrip("/?&").replace("?", "&"):
                continue
            sure = "?" in mark[0] or "&" in mark[0] or re.search(r"page|part|стр", mark[0], re.I)
            around = " ".join(" ".join([*(p.get("class") or []), str(p.get("id") or ""), str(p.get("aria-label") or "")]) for p in [link, *list(link.parents)[:4]])
            if sure or "next" in (link.get("rel") or []) or _PAGER.search(around):  # "/story-2" may also be another story
                return address
    return ""


def terms(text: str, limit: int = 40) -> Counter[str]:
    """What a text talks about most: beginnings of its frequent long words."""
    words = (w.lower() for w in re.findall(r"[^\W\d_]{5,}", text))
    return Counter(dict(Counter(_stem(w) for w in words if w not in _COMMON and w not in _FILLER).most_common(limit)))


def on_subject(text: str, queries: list[str]) -> float:
    return max((coverage(q, text) for q in queries), default=0.0)


def speaks_of(title: str, text: str, queries: list[str]) -> bool:
    """Whether a page is about the subject, and not merely on a site about it: its words are in the title or all over the text."""
    low = text[:6000].lower()
    for query in queries:
        words = [w for w in re.findall(r"[^\W_]{4,}", query.lower()) if w not in _FILLER and w not in _COMMON]
        beginnings = [w[: max(4, len(w) - (3 if detect_lang(w) == "RU" else 2))] for w in words]
        if not beginnings:
            continue
        in_title = sum(bool(re.search(rf"\b{re.escape(b)}", title.lower())) for b in beginnings) / len(beginnings)
        in_text = [len(re.findall(rf"\b{re.escape(b)}", low)) for b in beginnings]
        if (in_title >= 0.5 and sum(in_text) >= 2) or sum(n >= 2 for n in in_text) / len(in_text) >= 0.6 and sum(in_text) * 350 >= len(low):
            return True
    return False


def links_on_subject(html: str, url: str, queries: list[str], known: Counter[str]) -> list[Link]:
    """Links inside the text itself, best first. Menus, tags, shops and files are left alone."""
    soup = BeautifulSoup(html, "html.parser")
    for chrome in soup(_CHROME):
        chrome.decompose()
    area = soup.find("article") or soup.find("main") or soup.body or soup
    here = same_page(url)
    best: dict[str, Link] = {}
    for a in area.find_all("a", href=True):
        address = urllib.parse.urljoin(url, str(a["href"]).strip()).split("#", 1)[0]
        text = re.sub(r"\s+", " ", a.get_text(" ", strip=True) or str(a.get("title") or "")).strip()
        if not address.startswith("http") or not 6 <= len(text) <= 160 or same_page(address) == here or _NOT_READING.search(urllib.parse.unquote(urllib.parse.urlsplit(address).path)):
            continue
        words = [_stem(w.lower()) for w in re.findall(r"[^\W\d_]{5,}", text)]
        familiar = sum(w in known for w in words) / len(words) if words else 0.0
        value = on_subject(text, queries) + 0.45 * familiar * min(1, len(words) / 2)
        if value >= 0.4 and not _OFFER.search(text) and value > best.get(same_page(address), Link("", "", 0)).value:
            best[same_page(address)] = Link(address, text, value)
    return sorted(best.values(), key=lambda link: -link.value)


class Visitor:
    """Opens pages politely: what robots.txt closes stays closed, and one site is not asked twice within a second."""

    def __init__(self, client: httpx.AsyncClient) -> None:
        self._client = client
        self._rules: dict[str, asyncio.Task[urllib.robotparser.RobotFileParser | None]] = {}
        self._turn: dict[str, asyncio.Lock] = {}
        self._last: dict[str, float] = {}

    async def _read_rules(self, root: str) -> urllib.robotparser.RobotFileParser | None:
        try:
            resp = await self._client.get(f"{root}/robots.txt", headers=DEFAULT_HEADERS, timeout=5)
        except httpx.HTTPError:
            return None
        if resp.status_code != 200 or "html" in resp.headers.get("content-type", ""):
            return None
        rules = urllib.robotparser.RobotFileParser()
        rules.parse(resp.text[:200_000].splitlines())
        return rules

    async def allowed(self, url: str) -> bool:
        parts = urllib.parse.urlsplit(url)
        root = f"{parts.scheme}://{parts.netloc}"
        if root not in self._rules:
            self._rules[root] = asyncio.create_task(self._read_rules(root))
        rules = await self._rules[root]
        return rules is None or rules.can_fetch("*", url)

    async def open(self, url: str, limit: int = 3 * 1024**2) -> Page | None:
        host = urllib.parse.urlsplit(url).hostname or ""
        async with self._turn.setdefault(host, asyncio.Lock()):
            wait = self._last.get(host, 0) + PAUSE - time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)
            try:
                async with self._client.stream("GET", url, headers=DEFAULT_HEADERS, timeout=httpx.Timeout(10, connect=5)) as resp:
                    if resp.status_code != 200 or "html" not in resp.headers.get("content-type", "").lower():
                        return None
                    body = b""
                    async for chunk in resp.aiter_bytes():
                        body += chunk
                        if len(body) > limit:
                            return None
                    return Page(str(resp.url), decode(body, resp.headers.get("content-type", "")))
            except httpx.HTTPError:
                return None
            finally:
                self._last[host] = time.monotonic()


def decode(body: bytes, kind: str) -> str:
    """The page as text, in the encoding named by the server or by the page itself."""
    named = re.search(r"charset=[\"']?([\w-]+)", kind) or re.search(r"charset=[\"']?([\w-]+)", body[:2048].decode("ascii", errors="ignore"), re.I)
    try:
        return body.decode(named.group(1) if named else "utf-8", errors="replace")
    except LookupError:
        return body.decode("utf-8", errors="replace")


def title_of(html: str) -> str:
    soup = BeautifulSoup(html[:200_000], "html.parser")
    heading = soup.find("h1")
    text = heading.get_text(" ", strip=True) if heading else ""
    return re.sub(r"\s+", " ", text or (soup.title.get_text(" ", strip=True) if soup.title else "")).strip()[:200]


def beginning(text: str, limit: int = 580) -> str:
    """The first full sentences of a saved text, without headings and lists."""
    lines = [line.strip() for line in text.splitlines() if len(line.strip()) > 60 and not re.match(r"[#|>*-]", line.strip())]
    start = re.sub(r"\*\*|__|`", "", " ".join(lines[:6]))
    return start if len(start) <= limit else start[: limit - 1].rsplit(" ", 1)[0] + "…"


def joined(parts: list[str]) -> str:
    """Texts of the pages of one article as one text, without the passages every page repeats."""
    seen: set[str] = set()
    out: list[str] = []
    for part in parts:
        for passage in re.split(r"\n\s*\n", part):
            key = re.sub(r"\W+", "", passage).lower()
            if key and (len(key) < 25 or key not in seen):
                seen.add(key)
                out.append(passage.strip())
    return "\n\n".join(out)


async def other_parts(visitor: Visitor, first: Page, read: Callable[[str, str], str], text: str) -> tuple[str, int]:
    """The rest of an article that is split into pages: the whole text and how many pages it took."""
    texts, page = [text], first
    for number in range(2, MAX_PARTS + 1):
        address = await asyncio.to_thread(next_part, page.html, first.url, number)
        if not address or not await visitor.allowed(address):
            break
        following = await visitor.open(address)
        if not following:
            break
        more = await asyncio.to_thread(read, following.html, following.url)
        if len(joined([*texts, more])) - len(joined(texts)) < 300:  # pages of comments repeat the same article
            break
        texts.append(more)
        page = following
    return joined(texts), len(texts)


class Knowledge:
    """What has been read so far, and how much each new page adds."""

    def __init__(self) -> None:
        self.known: Counter[str] = Counter()
        self.gains: list[float] = []

    def learn(self, text: str) -> float:
        """The share of the page's main terms not met before. Languages do not share words, so they are compared apart."""
        found = Counter({f"{detect_lang(t)}:{t}": n for t, n in terms(text).items()})
        gain = sum(t not in self.known for t in found) / len(found) if len(found) >= 8 else 0.0
        self.known.update(found.keys())
        self.gains.append(gain)
        return gain

    @property
    def words(self) -> Counter[str]:
        """Terms met on more than one page: these describe the subject and not a single site."""
        return Counter({t.split(":", 1)[1]: n for t, n in self.known.items() if n > 1})

    @property
    def enough(self) -> bool:
        return len(self.gains) >= 4 and sum(self.gains[-3:]) / 3 < LITTLE_NEW


async def follow(
    seeds: list[Page],
    knowledge: Knowledge,
    queries: list[str],
    visitor: Visitor,
    take: Callable[[Page, Link], Awaitable[str]],
    may_open: Callable[[Link], bool],
    seen: set[str],
) -> str:
    """Goes by links from the pages already read, the most promising first. Returns why it stopped: enough, nothing, limit.

    take(page, link) reads and keeps a page; it returns its text, or nothing when the page is off the subject.
    """
    began = time.monotonic()
    waiting: dict[str, Link] = {}
    per_site: Counter[str] = Counter()

    def _add(page: Page, depth: int) -> None:
        for link in links_on_subject(page.html, page.url, queries, knowledge.words)[:12]:
            key = same_page(link.url)
            if key not in seen and may_open(link):
                link.depth, link.parent, link.value = depth, page.url, link.value - 0.12 * (depth - 1)
                if key not in waiting or waiting[key].value < link.value:
                    waiting[key] = link

    def _site(link: Link) -> str:
        return (urllib.parse.urlsplit(link.url).hostname or "").removeprefix("www.")

    for page in seeds:
        _add(page, 1)
    opened = 0
    while waiting and opened < MAX_PAGES and time.monotonic() - began < MAX_SECONDS:
        batch: list[Link] = []
        for key, link in sorted(waiting.items(), key=lambda item: -item[1].value):
            if per_site[_site(link)] >= MAX_PER_SITE:
                del waiting[key]
            elif len(batch) < min(AT_ONCE, MAX_PAGES - opened) and _site(link) not in {_site(b) for b in batch}:
                batch.append(waiting.pop(key))
        if not batch:
            break

        async def _visit(link: Link) -> None:
            seen.add(same_page(link.url))
            if not await visitor.allowed(link.url):
                return
            page = await visitor.open(link.url)
            if not page:
                return
            seen.add(same_page(page.url))
            text = await take(page, link)
            if text:
                knowledge.learn(text)
                if link.depth < MAX_DEPTH:
                    _add(page, link.depth + 1)

        for link in batch:
            per_site[_site(link)] += 1
        opened += len(batch)
        await asyncio.gather(*(_visit(link) for link in batch))
        if knowledge.enough:
            return "enough"
    return "limit" if waiting else "nothing"
