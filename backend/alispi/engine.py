"""Async multilingual crawl orchestrator: 5 source categories, 2-wave Deep Research, live highlights & Q&A."""

from __future__ import annotations

import asyncio
import hashlib
import logging
import re
import time
import urllib.parse
import uuid
from collections.abc import Awaitable, Callable, Coroutine
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import httpx

from . import mindmap
from .config import RuntimeConfig
from .deeper import MAX_PAGES, Knowledge, Link, Page, Visitor, beginning, follow, same_page, speaks_of, title_of
from .enrich import enrich_results, read_whole
from .exporter import export_crawl_to_folder, site_of
from .models import AskResponse, CrawlRequest, CrawlResponse, CrawlResult, RawCandidate, TargetLang
from .relevance import detect_lang, in_language, is_named, is_relevant, on_topic, resolve_languages, score, subject
from .safety import SafetyVerdict, check_query_safety, effective_safe_search, is_safe_candidate
from .sources.browser import BrowserSession
from .sources.fetcher import fetch_page_excerpt, fetch_page_videos, refuse_local, silent_hosts
from .sources.forums import search_forums
from .sources.github import enrich_github_readme, search_github
from .sources.papers import search_papers
from .sources.video import SEARCH_ROUNDS, enrich_youtube_transcript, search_other_sites, search_youtube
from .sources.web import search_web_multilingual
from .topics import ALL_SOURCES, classify, fitting_sources, is_tech_community
from .translator import TranslatorSynthesizer, extract_highlights

log = logging.getLogger("uvicorn.error")

# Sites with a search of their own: links to them from articles are not opened as articles
_OTHER_KINDS = ("wikipedia.org", "youtube.com", "youtu.be", "github.com", "facebook.com", "twitter.com", "x.com", "t.me", "vk.com", "instagram.com", "pinterest.com", "amazon.com", "linkedin.com")
READ_SECONDS = 20  # for one article with all its pages
MAX_OTHER_VIDEOS = 20  # per round of search for replacements

EventEmitter = Callable[[dict[str, Any]], Awaitable[None]]


async def _noop_emit(_event: dict[str, Any]) -> None:
    return None


def _same_video(cand: RawCandidate, others: list[RawCandidate]) -> bool:
    """The same video uploaded twice: one title on one site."""
    if cand.type != "video":
        return False

    def _name(c: RawCandidate) -> str:
        return re.sub(r"\W+", "", c.title).lower()

    return any(c.type == "video" and c.source == cand.source and _name(c) == _name(cand) for c in others)


class ProgressReporter:
    """Turns crawl stages into one overall fraction that never goes backwards."""

    def __init__(self, send: EventEmitter, waves: int = 1) -> None:
        self._send = send
        self._span = 0.75 / waves
        self._best = 0.0

    async def report(
        self, stage: str, done: int = 0, total: int = 0, wave: int = 1, part: float | None = None
    ) -> None:
        """`part` overrides done/total for stages with finer progress, such as video bytes."""
        stage_percent = None if part is None else round(part * 100)
        if part is None:
            part = done / total if total else 0.0
        base = self._span * (wave - 1)
        fraction = {
            "search": base + self._span * 0.35 * part,
            "read": base + self._span * (0.35 + 0.65 * part),
            "deeper": base + self._span * part,
            "summary": 0.76,
            "save": 0.80,
            "video": 0.80 + 0.19 * part,
        }[stage]
        self._best = max(self._best, fraction)
        await self._send({
            "event": "progress",
            "stage": stage,
            "done": done,
            "total": total,
            "wave": wave,
            "fraction": round(self._best, 3),
            "stage_percent": stage_percent,
        })


def _video_pool(req: CrawlRequest) -> int:
    """How many videos to look for: a few spare ones replace those that cannot be downloaded."""
    if not req.max_videos:
        return 0
    return req.max_videos + (2 if req.download_videos and req.save_to_folder else 0)


class SessionMemory:
    """In-memory ring buffer storing recent crawl sessions for follow-up Ask Results Q&A."""

    def __init__(self, max_sessions: int = 12) -> None:
        self._max = max_sessions
        self._sessions: dict[str, list[CrawlResult]] = {}
        self._order: list[str] = []

    def save(self, session_id: str, results: list[CrawlResult]) -> None:
        self._sessions[session_id] = list(results)
        if session_id in self._order:
            self._order.remove(session_id)
        self._order.append(session_id)
        while len(self._order) > self._max:
            oldest = self._order.pop(0)
            self._sessions.pop(oldest, None)

    def get(self, session_id: str = "") -> list[CrawlResult]:
        if session_id and session_id in self._sessions:
            return self._sessions[session_id]
        if self._order:
            return self._sessions.get(self._order[-1], [])
        return []


session_memory = SessionMemory()


@dataclass
class Controls:
    """What the user may change while the spider is out."""

    enough: asyncio.Event = field(default_factory=asyncio.Event)  # finish now with what is found
    digs: asyncio.Queue[str] = field(default_factory=asyncio.Queue)  # topics to look at closer
    unwanted: set[str] = field(default_factory=set)  # ids of topics to leave out
    searching: bool = True


@dataclass
class _Hunt:
    """The state of one search."""

    controls: Controls
    visitor: Visitor
    queries: list[str] = field(default_factory=list)
    expanded: dict[str, str] = field(default_factory=dict)
    waves: int = 1
    followup: str = ""
    seen: set[str] = field(default_factory=set)
    got: list[CrawlResult] = field(default_factory=list)  # in the order of finding
    order: list[str] = field(default_factory=list)  # ids in the order of rank
    pages: dict[str, Page] = field(default_factory=dict)
    topics: list[mindmap.Topic] = field(default_factory=list)
    names: dict[tuple[str, str], str] = field(default_factory=dict)
    drawing: asyncio.Lock = field(default_factory=asyncio.Lock)
    drawn: int = 0

    def ranked(self) -> list[CrawlResult]:
        rank = {id_: i for i, id_ in enumerate(self.order)}
        return sorted(self.got, key=lambda r: rank.get(r.id, len(rank)))


async def _unless_enough(work: Coroutine[Any, Any, None], enough: asyncio.Event) -> None:
    """Runs the search until it is over or the user has enough."""
    task, stop = asyncio.create_task(work), asyncio.create_task(enough.wait())
    try:
        await asyncio.wait({task, stop}, return_when=asyncio.FIRST_COMPLETED)
        if task.done():
            task.result()
    finally:
        for t in (task, stop):
            t.cancel()
        await asyncio.gather(task, stop, return_exceptions=True)


class CrawlEngine:
    """Coordinates query fan-out, parallel multi-source discovery, Deep Research Wave-2, live highlights & synthesis."""

    def __init__(self, cfg: RuntimeConfig) -> None:
        self.cfg = cfg
        self.hunt: _Hunt | None = None

    async def run(self, req: CrawlRequest, emit: EventEmitter | None = None, controls: Controls | None = None) -> CrawlResponse:
        controls = controls or Controls()
        safe_search = effective_safe_search(req.query, self.cfg.safe_search, req.allow_adult)
        if safe_search != self.cfg.safe_search:
            return await CrawlEngine(self.cfg.model_copy(update={"safe_search": safe_search})).run(req, emit, controls)

        send = emit or _noop_emit
        started = time.perf_counter()
        session_id = uuid.uuid4().hex[:10]
        req = req.model_copy(update={"languages": resolve_languages(req.query, req.languages)})

        async def _blocked(verdict: SafetyVerdict) -> CrawlResponse:
            msg = verdict.message(req.target_lang)
            await send({"event": "error", "code": "safety_blocked", "message": msg})
            return CrawlResponse(
                session_id=session_id,
                query=req.query,
                target_lang=req.target_lang,
                expanded_queries={},
                summary=msg,
                llm_provider=self.cfg.active_llm_provider,
                elapsed_seconds=round(time.perf_counter() - started, 2),
                waves_completed=0,
                results=[],
            )

        verdict = check_query_safety(req.query, safe_search=self.cfg.safe_search)
        if not verdict.allowed:
            return await _blocked(verdict)

        await send({
            "event": "portal_open",
            "session_id": session_id,
            "query": req.query,
            "target_lang": req.target_lang,
            "languages": req.languages,
            "deep_research": req.deep_research,
            "llm_provider": self.cfg.active_llm_provider,
        })

        async with httpx.AsyncClient(
            follow_redirects=True, timeout=self.cfg.http_timeout, event_hooks={"request": [refuse_local]}
        ) as client:
            translator = TranslatorSynthesizer(self.cfg, client)
            progress = ProgressReporter(send, waves=3 if req.deep_research and not req.browser_mode else 1)
            hunt = self.hunt = _Hunt(controls, Visitor(client))

            # The word lists know Russian and English, so queries in other languages are judged by their translation
            english = await translator.translate_text(req.query, "EN")
            verdict = check_query_safety(english, safe_search=self.cfg.safe_search)
            if not verdict.allowed:
                return await _blocked(verdict)

            if req.browser_mode:
                return await self._run_browser(client, translator, req, send, session_id, started, progress)

            await progress.report("search")
            await _unless_enough(self._search(client, translator, req, send, progress, hunt), controls.enough)
            return await self._finish(
                translator, req, send, session_id, started, hunt.expanded or {detect_lang(req.query): req.query}, hunt.ranked(),
                hunt.waves, hunt.followup, progress,
            )

    async def _search(
        self,
        client: httpx.AsyncClient,
        translator: TranslatorSynthesizer,
        req: CrawlRequest,
        send: EventEmitter,
        progress: ProgressReporter,
        hunt: _Hunt,
    ) -> None:
        """Everything before the report: the waves, going deeper by links and what the user asks for on the way."""
        ru = req.target_lang == "ru"

        async def _log(russian: str, english: str) -> None:
            await send({"event": "log", "message": russian if ru else english})

        # 1. Expand query across requested languages in parallel
        langs = ", ".join(req.languages)
        await _log(
            f"Волна 1: перевожу запрос на {len(req.languages)} языков ({langs})...",
            f"Wave 1: expanding query across {len(req.languages)} languages ({langs})...",
        )
        expanded = hunt.expanded = await translator.expand_queries(req.query, req.languages)
        hunt.queries = list(dict.fromkeys([req.query, *expanded.values()]))
        await send({"event": "queries_expanded", "queries": expanded})
        digger = asyncio.create_task(self._dig(client, translator, req, send, hunt))
        try:
            # 2. Wave 1 discovery + deep crawl
            limit = req.max_results if not req.deep_research else max(8, int(req.max_results * 0.65))
            candidates = await self._discover_wave(
                client=client, expanded=expanded, sources=req.sources, limit=limit, wave=1, seen_urls=hunt.seen, video_pool=_video_pool(req)
            )
            found = await self._crawl_candidates(client, translator, candidates, req, send, progress=progress)

            # 3. Deep Research: a second search about what the first one has brought, then by links from page to page
            if req.deep_research and found:
                await self._draw_map(translator, req, send, last=True)
                followup = await translator.plan_followup_query(req.query, found, [t.name for t in hunt.topics if len(t.key) > 1])
                if followup and check_query_safety(followup, safe_search=self.cfg.safe_search).allowed:
                    hunt.waves, hunt.followup = 2, followup
                    await progress.report("search", wave=2)
                    await send({"event": "wave_started", "wave": 2, "query": followup})
                    await _log(f"Волна 2 (Deep Research): копаю глубже → «{followup}»", f'Wave 2 (Deep Research): digging deeper → "{followup}"')
                    candidates = await self._discover_wave(
                        client=client,
                        expanded=await translator.expand_queries(followup, list(expanded)[:4] or ["EN"]),
                        sources=req.sources,
                        limit=max(3, req.max_results - len(hunt.got)),
                        wave=2,
                        seen_urls=hunt.seen,
                        about=expanded,
                    )
                    await self._crawl_candidates(client, translator, candidates, req, send, progress=progress)
                if "article" in req.sources:
                    await self._go_deeper(client, translator, req, send, progress, hunt)

            # 4. If video results are scarce, extract direct video links from captured web pages
            if "video" in req.sources and req.deep_crawl:
                missing = _video_pool(req) - sum(r.type == "video" for r in hunt.got)
                if missing > 0:
                    videos = await self._extract_videos_from_articles(
                        client, hunt.ranked(), needed=missing, seen_urls=hunt.seen, expanded=expanded
                    )
                    await self._crawl_candidates(client, translator, videos, req, send)
            await hunt.controls.digs.join()
        finally:
            digger.cancel()
            await asyncio.gather(digger, return_exceptions=True)

    async def _dig(self, client: httpx.AsyncClient, translator: TranslatorSynthesizer, req: CrawlRequest, send: EventEmitter, hunt: _Hunt) -> None:
        """Looks closer at the topics the user points to, while the search goes on."""
        while True:
            topic = await hunt.controls.digs.get()
            try:
                await self._look_closer(client, translator, req, send, hunt, topic, 5)
            except Exception as exc:
                log.warning("Could not dig: %s", type(exc).__name__)
            finally:
                hunt.controls.digs.task_done()

    async def _look_closer(
        self, client: httpx.AsyncClient, translator: TranslatorSynthesizer, req: CrawlRequest, send: EventEmitter, hunt: _Hunt, topic: str, limit: int
    ) -> None:
        """A small search about one topic of the subject."""
        query = f"{subject(req.query)} {topic}"
        if not check_query_safety(query, safe_search=self.cfg.safe_search).allowed:
            return
        await send({"event": "log", "message": f"Копаю: {topic}" if req.target_lang == "ru" else f"Digging: {topic}"})
        candidates = await self._discover_wave(
            client=client,
            expanded=await translator.expand_queries(query, list(hunt.expanded)[:2]),
            sources=["article"] if "article" in req.sources else req.sources,
            limit=limit,
            wave=max(2, hunt.waves),
            seen_urls=hunt.seen,
            about=hunt.expanded,
        )
        await self._crawl_candidates(client, translator, candidates, req, send)

    async def _go_deeper(
        self,
        client: httpx.AsyncClient,
        translator: TranslatorSynthesizer,
        req: CrawlRequest,
        send: EventEmitter,
        progress: ProgressReporter,
        hunt: _Hunt,
    ) -> None:
        """By links on the subject from the pages already read, until new pages stop adding anything."""
        ru = req.target_lang == "ru"
        knowledge = Knowledge()
        for r in hunt.got:
            if text := str(r.extra.get("page_text") or ""):
                knowledge.learn(text)
        knowledge.gains.clear()  # only the pages opened from here on say when to stop
        blocked = set(self.cfg.blocked_domains)

        def _may_open(link: Link) -> bool:
            host = (urllib.parse.urlparse(link.url).hostname or "").removeprefix("www.")
            return not host.endswith(_OTHER_KINDS) and is_safe_candidate(
                link.url, link.text, link.text, extra_blocked_domains=blocked, safe_search=self.cfg.safe_search
            )

        opened = 0

        async def _take(page: Page, link: Link) -> str:
            nonlocal opened
            opened += 1
            await progress.report("deeper", opened, MAX_PAGES, 3)
            if not _may_open(Link(page.url, link.text, 0)):
                return ""  # a short link that leads to a shop or a social network
            host = (urllib.parse.urlparse(page.url).hostname or "").removeprefix("www.")
            cand = RawCandidate(
                id="ln-" + hashlib.md5(page.url.encode()).hexdigest()[:8], type="article", lang="EN", source=host, url=page.url,
                title=title_of(page.html) or link.text, wave=3, extra={"via": link.parent, "anchor": link.text, "tags": [host]},
            )
            await read_whole(client, cand, hunt.visitor, page)
            text = str(cand.extra.get("page_text") or "")
            cand.lang = detect_lang(f"{cand.title} {text[:300]}")
            cand.snippet = beginning(text)
            if len(text) < 500 or not speaks_of(cand.title, text, hunt.queries) or (cand.lang != "EN" and cand.lang not in hunt.expanded):
                return ""  # the link led away from the subject: this branch ends here
            if not is_safe_candidate(cand.url, cand.title, cand.snippet, extra_blocked_domains=blocked, safe_search=self.cfg.safe_search):
                return ""
            await self._crawl_candidates(client, translator, [cand], req, send)
            return text

        await send({"event": "log", "message": "Иду дальше по ссылкам..." if ru else "Following links..."})
        await progress.report("deeper", 0, MAX_PAGES, 3)
        why = await follow(list(hunt.pages.values()), knowledge, hunt.queries, hunt.visitor, _take, _may_open, hunt.seen)
        if why == "nothing" and len(knowledge.gains) < 6:  # few links on these sites: ask the search about the largest topics instead
            wanted = [t for t in hunt.topics if t.id not in hunt.controls.unwanted]
            for topic in sorted(wanted, key=lambda t: len(t.key) < 2)[:3]:  # "event horizon" leads further than "star"
                await self._look_closer(client, translator, req, send, hunt, topic.name, 3)
        log.info("Deeper: %s pages, gains %s, stopped: %s", opened, [round(g, 2) for g in knowledge.gains], why)
        said = {
            "enough": ("Новые страницы повторяют уже найденное, дальше не иду", "New pages repeat what is already found, stopping here"),
            "limit": ("Прошёл достаточно страниц, останавливаюсь", "Enough pages for one search, stopping here"),
            "nothing": ("Ссылки по теме закончились", "No more links on the subject"),
        }[why]
        await send({"event": "log", "message": said[0 if ru else 1]})

    async def _draw_map(self, translator: TranslatorSynthesizer, req: CrawlRequest, send: EventEmitter, last: bool = False) -> None:
        """Sends the map of topics as it stands now. While one is being drawn, others wait for the next find."""
        hunt = self.hunt
        if not hunt or len(hunt.got) < 3 or (hunt.drawing.locked() and not last):
            return
        async with hunt.drawing:
            if len(hunt.got) == hunt.drawn:
                return
            hunt.drawn = len(hunt.got)
            before = [(t.id, t.ids) for t in hunt.topics]
            hunt.topics = await self._topics(translator, req, hunt)
            if [(t.id, t.ids) for t in hunt.topics] == before:
                return
            await send({
                "event": "map",
                "topics": [{"id": t.id, "name": t.name, "ids": t.ids, "sites": t.sites, "says": t.says, "source": t.source} for t in hunt.topics if t.id not in hunt.controls.unwanted],
            })

    async def _topics(self, translator: TranslatorSynthesizer, req: CrawlRequest, hunt: _Hunt) -> list[mindmap.Topic]:
        results = list(hunt.got)
        own = req.target_lang.upper()
        groups = mindmap.split_by_language([r for r in results if r.type != "video"])
        # Topics are named by the pages in the reader's language; without enough of them, by the largest group
        lead = own if len(groups.get(own, [])) >= 3 else max(groups, key=lambda code: len(groups[code]), default=own)
        found = await asyncio.to_thread(mindmap.topics, groups.get(lead, []), hunt.queries, lead, [t.id for t in hunt.topics])

        technical = classify(hunt.queries).technical

        async def _named(name: str, lang: str) -> str:
            if (name, lang) not in hunt.names:
                hunt.names[(name, lang)] = (await translator.translate_text(name, lang)).strip(" .")
            return hunt.names[(name, lang)]

        for topic in found:
            for code, pages in groups.items():
                if code != lead and code in ("RU", "EN"):  # the same topic in the other language
                    other = await _named(topic.name, code)
                    if other != topic.name:
                        topic.ids += [i for i in mindmap.pages_about(other, pages, hunt.queries) if i not in topic.ids]
            topic.ids += [i for i in mindmap.pages_about(topic.name, [r for r in results if r.type == "video"], hunt.queries) if i not in topic.ids]
            if lead != own and not technical:  # await and async are names, not words
                name = await _named(topic.name, own)
                topic.name = name[:1].upper() + name[1:]
        taken: set[str] = set()
        said = {t.id: (t.says, t.source) for t in hunt.topics if t.says}
        for topic in found:
            if topic.id in said:  # what is being read stays where it is
                topic.says, topic.source = said[topic.id]
                taken.add(topic.says)
        for topic in found:
            if not topic.says:
                await asyncio.to_thread(mindmap.explain, topic, results, hunt.queries, req.target_lang, taken)
        return found

    async def _extract_videos_from_articles(
        self,
        client: httpx.AsyncClient,
        results: list[CrawlResult],
        needed: int,
        seen_urls: set[str],
        expanded: dict[str, str] | None = None,
    ) -> list[RawCandidate]:
        """Follow captured web/listing pages in normal mode to collect query-relevant video links."""
        targets = [
            r
            for r in results
            if r.type == "article"
            and not any(skip in r.source.lower() for skip in ("wikipedia.org", "news.google.com", "github.com"))
        ][:8]
        if not targets:
            return []

        queries = expanded or {}
        query_texts = list(queries.values())
        batches = await asyncio.gather(
            *(fetch_page_videos(client, r.url, limit=max(4, needed), queries=query_texts) for r in targets),
            return_exceptions=True,
        )
        extra_blocked = set(self.cfg.blocked_domains)
        picked: list[RawCandidate] = []
        for parent, batch in zip(targets, batches):
            if not isinstance(batch, list):
                continue
            for vurl, vtitle, referer in batch:
                if same_page(vurl) in seen_urls:
                    continue
                if not is_safe_candidate(
                    vurl, vtitle, vtitle, extra_blocked_domains=extra_blocked, safe_search=self.cfg.safe_search
                ):
                    continue
                if referer and not is_safe_candidate(
                    referer, vtitle, vtitle, extra_blocked_domains=extra_blocked, safe_search=self.cfg.safe_search
                ):
                    continue
                cand = RawCandidate(id="", type="video", lang="EN", source="", url=vurl, title=vtitle)
                if queries and not is_relevant(cand, queries, set(queries)):
                    continue
                seen_urls.add(same_page(vurl))
                host = (urllib.parse.urlparse(referer or vurl).hostname or parent.source).removeprefix("www.")
                picked.append(
                    RawCandidate(
                        id="vd-" + hashlib.md5(vurl.encode()).hexdigest()[:8],
                        type="video",
                        lang=parent.original_lang,
                        source=host,
                        url=vurl,
                        title=vtitle,
                        snippet=vtitle,
                        meta=f"Video · {host}",
                        wave=parent.wave,
                        extra={"channel": host, "tags": [host, parent.original_lang], "referer": referer},
                    )
                )
        if expanded and picked:
            picked.sort(key=lambda c: score(c, expanded), reverse=True)
        # Spread across different domains (at most 2 per host first) so one failing site never takes all slots
        diverse: list[RawCandidate] = []
        overflow: list[RawCandidate] = []
        per_host: dict[str, int] = {}
        for cand in picked:
            h = cand.source.lower()
            if per_host.get(h, 0) < 2:
                per_host[h] = per_host.get(h, 0) + 1
                diverse.append(cand)
            else:
                overflow.append(cand)
        return (diverse + overflow)[:needed]

    async def _find_other_videos(
        self,
        client: httpx.AsyncClient,
        expanded: dict[str, str],
        known: list[CrawlResult],
        blocked: set[str],
        number: int = 0,
    ) -> list[RawCandidate]:
        """Relevant videos from sites that answer, best first and alternating between sites. Silent sites join `blocked`."""
        seen = {same_page(r.url) for r in known}
        videos, pages = await search_other_sites(self.cfg, expanded, number)
        extra_blocked = set(self.cfg.blocked_domains)

        def _fits(cand: RawCandidate) -> bool:
            return (
                same_page(cand.url) not in seen
                and site_of(cand.url) not in blocked
                and is_relevant(cand, expanded, set(expanded))
                and is_safe_candidate(
                    cand.url, cand.title, cand.snippet, extra_blocked_domains=extra_blocked, safe_search=self.cfg.safe_search
                )
            )

        videos, pages = [c for c in videos if _fits(c)], [c for c in pages if _fits(c)]
        hosts = {urllib.parse.urlparse(c.url).hostname or "" for c in (*videos, *pages)} - {""}
        blocked |= {site_of(f"https://{host}") for host in await silent_hosts(client, hosts)}
        found = [c for c in videos if _fits(c)]
        if len({site_of(c.url) for c in found}) < 4:
            parents = [
                CrawlResult(
                    id=p.id, type="article", original_lang=p.lang, target_lang="en", source=p.source, url=p.url,
                    original_title=p.title, original_snippet=p.snippet, translated_title=p.title, translated_snippet=p.snippet,
                )
                for p in pages
                if _fits(p)
            ]
            inside = await self._extract_videos_from_articles(client, parents, needed=16, seen_urls=seen, expanded=expanded)
            found += [c for c in inside if site_of(c.url) not in blocked]
        found.sort(key=lambda c: score(c, expanded), reverse=True)
        turn: dict[str, int] = {}
        order: dict[str, int] = {}
        for cand in found:
            site = site_of(cand.url)
            order.setdefault(cand.url, turn.get(site, 0))
            turn[site] = turn.get(site, 0) + 1
        unique = list({c.url: c for c in found}.values())
        return sorted(unique, key=lambda c: (not is_named(c, expanded.values()), order[c.url]))[:MAX_OTHER_VIDEOS]

    async def _run_browser(
        self,
        client: httpx.AsyncClient,
        translator: TranslatorSynthesizer,
        req: CrawlRequest,
        send: EventEmitter,
        session_id: str,
        started: float,
        progress: ProgressReporter,
    ) -> CrawlResponse:
        """Browser Mode: search in real browser windows and read a small number of pages."""

        async def _log(ru: str, en: str) -> None:
            await send({"event": "log", "message": ru if req.target_lang == "ru" else en})

        queries = {detect_lang(req.query): req.query}
        await send({"event": "queries_expanded", "queries": queries})
        max_videos = _video_pool(req) if "video" in req.sources else 0
        max_pages = req.max_results if set(req.sources) - {"video"} else 0

        hunt = self.hunt
        assert hunt is not None  # set by run()
        hunt.expanded, hunt.queries = queries, [req.query]
        skipped: list[str] = []

        async def _look() -> None:
            async with BrowserSession(self.cfg, _log, send) as browser:
                browser.confirm_age = req.allow_adult
                candidates = await browser.discover(
                    req.query,
                    max_pages=max_pages,
                    max_videos=max_videos,
                    on_progress=lambda done, total: progress.report("search", done, total),
                )
                skipped.extend(browser.skipped_engines)
                await self._crawl_candidates(client, translator, candidates, req, send, read_page=browser.read, progress=progress)

            await send({"event": "browsers_closed"})

            # Fill any remaining video slots with videos embedded in the pages we just read
            known = {c.url for c in candidates}
            embedded: list[RawCandidate] = []
            for video in browser.embedded_videos:
                if len(embedded) + sum(c.type == "video" for c in candidates) >= max_videos:
                    break
                if video.url not in known:
                    known.add(video.url)
                    embedded.append(video)
            await self._crawl_candidates(client, translator, embedded, req, send)

        await _unless_enough(_look(), hunt.controls.enough)
        if hunt.controls.enough.is_set():
            await send({"event": "browsers_closed"})
        return await self._finish(
            translator, req, send, session_id, started, queries, hunt.ranked(), 1, "", progress, skipped
        )

    async def _finish(
        self,
        translator: TranslatorSynthesizer,
        req: CrawlRequest,
        send: EventEmitter,
        session_id: str,
        started: float,
        expanded: dict[str, str],
        all_results: list[CrawlResult],
        waves_completed: int,
        followup_query: str,
        progress: ProgressReporter,
        skipped: list[str] | None = None,
    ) -> CrawlResponse:
        hunt = self.hunt
        enough = hunt.controls.enough if hunt else asyncio.Event()
        if hunt:
            hunt.controls.searching = False
            await self._draw_map(translator, req, send, last=True)
            # Pages that speak only of what the user did not want
            kept = {i for t in hunt.topics if t.id not in hunt.controls.unwanted for i in t.ids}
            dropped = {i for t in hunt.topics if t.id in hunt.controls.unwanted for i in t.ids} - kept
            all_results = [r for r in all_results if r.id not in dropped]

        # Save in session memory for instant Ask Results follow-up Q&A
        session_memory.save(session_id, all_results)

        # 4. Synthesize cross-lingual summary
        await progress.report("summary")
        summary = await translator.synthesize_summary(
            req.query, req.target_lang, all_results, waves=waves_completed
        )
        summarized = list(all_results)

        def _recount() -> str:
            return translator.recount(summary, summarized, req.query, req.target_lang, all_results, waves=waves_completed)

        # 5. Auto-export into organized local Desktop folder (+ optional MP4 downloads)
        export_path = report_path = ""
        videos_downloaded = 0
        video_failures: list[dict[str, str]] = []
        save_error = ""
        if req.save_to_folder and all_results:
            await progress.report("save")
            await send({
                "event": "log",
                "message": (
                    "Сохраняю найденные материалы в папку..."
                    + (" (и скачиваю MP4...)" if req.download_videos else "")
                    if req.target_lang == "ru"
                    else "Saving research pack to folder..."
                    + (" (downloading MP4...)" if req.download_videos else "")
                ),
            })
            others: list[RawCandidate] = []
            rounds = iter(range(SEARCH_ROUNDS))

            async def _more_videos(missing: int, blocked: set[str]) -> list[CrawlResult]:
                nonlocal others
                others = [c for c in others if site_of(c.url) not in blocked]
                while not others and (number := next(rounds, None)) is not None:
                    step = f"{number + 1}/{SEARCH_ROUNDS}"
                    await send({
                        "event": "log",
                        "message": (
                            f"Ищу видео на других сайтах, круг {step}..."
                            if req.target_lang == "ru"
                            else f"Looking for videos on other sites, round {step}..."
                        ),
                    })
                    others = await self._find_other_videos(translator.client, expanded, all_results, blocked, number)
                batch, others = others[: missing + 1], others[missing + 1 :]
                return await self._crawl_candidates(translator.client, translator, batch, req, send)

            try:
                exp = await export_crawl_to_folder(
                    base_dir=Path(self.cfg.export_dir),
                    query=req.query,
                    target_lang=req.target_lang,
                    expanded_queries=expanded,
                    summary=summary,
                    results=all_results,
                    download_videos=req.download_videos and not enough.is_set(),
                    enough=enough,
                    max_video_downloads=req.max_videos,
                    on_video=lambda done, total, part: progress.report("video", done, total, part=part),
                    more_videos=_more_videos,
                    enrich=lambda found, names, folders: enrich_results(
                        translator.client, self.cfg, found, names, folders, save_code=req.save_code, enough=enough
                    ),
                    recount=_recount,
                    summary_is_prose=self.cfg.active_llm_provider != "none",
                )
                report_path = exp["report_path"]
                summary = _recount()
                session_memory.save(session_id, all_results)  # now with the videos found on other sites
                video_failures = exp["video_failures"]
                export_path = exp["export_path"]
                videos_downloaded = exp["videos_downloaded"]
                await send({
                    "event": "export_ready",
                    "export_path": export_path,
                    "report_path": report_path,
                    "files_saved": exp["files_saved"],
                    "videos_downloaded": videos_downloaded,
                })
            except Exception as exc:
                save_error = str(exc)[:160] or type(exc).__name__
                await send({
                    "event": "log",
                    "message": f"Не удалось сохранить папку: {exc}" if req.target_lang == "ru" else f"Export failed: {exc}",
                })

        elapsed = round(time.perf_counter() - started, 2)

        await send({
            "event": "summary_ready",
            "session_id": session_id,
            "summary": summary,
            "followup_query": followup_query,
            "waves_completed": waves_completed,
            "export_path": export_path,
            "videos_downloaded": videos_downloaded,
            "llm_provider": self.cfg.active_llm_provider,
            "elapsed_seconds": elapsed,
        })

        await send({
            "event": "crawl_complete",
            "session_id": session_id,
            "total": len(all_results),
            "pages": sum(r.type != "video" for r in all_results),
            "videos": sum(r.type == "video" for r in all_results),
            "video_failures": video_failures,
            "skipped_sources": skipped or [],
            "save_error": save_error,
            "waves_completed": waves_completed,
            "export_path": export_path,
            "videos_downloaded": videos_downloaded,
            "elapsed_seconds": elapsed,
        })

        return CrawlResponse(
            session_id=session_id,
            query=req.query,
            target_lang=req.target_lang,
            expanded_queries=expanded,
            followup_query=followup_query,
            summary=summary,
            llm_provider=self.cfg.active_llm_provider,
            elapsed_seconds=elapsed,
            waves_completed=waves_completed,
            export_path=export_path,
            videos_downloaded=videos_downloaded,
            results=all_results,
        )

    async def ask(self, question: str, target_lang: TargetLang, session_id: str = "") -> AskResponse:
        verdict = check_query_safety(question, safe_search="off")
        if not verdict.allowed:
            return AskResponse(
                question=question,
                answer=verdict.message(target_lang),
                citations=[],
                llm_provider=self.cfg.active_llm_provider,
            )

        results = session_memory.get(session_id)
        async with httpx.AsyncClient(follow_redirects=True, timeout=self.cfg.http_timeout) as client:
            translator = TranslatorSynthesizer(self.cfg, client)
            answer, citations = await translator.answer_question(question, target_lang, results)
            return AskResponse(
                question=question,
                answer=answer,
                citations=citations,
                llm_provider=self.cfg.active_llm_provider,
            )

    async def _discover_wave(
        self,
        client: httpx.AsyncClient,
        expanded: dict[str, str],
        sources: list[str],
        limit: int,
        wave: int,
        seen_urls: set[str],
        video_pool: int = 0,
        about: dict[str, str] | None = None,
    ) -> list[RawCandidate]:
        """`about` holds the user's own query when `expanded` is a narrower one: finds are judged by what was asked."""
        about = about or expanded
        topic = classify(list(expanded.values()))
        source_set = fitting_sources(sources, topic)
        tech_communities = topic.technical or set(sources) != ALL_SOURCES
        mixed = len(source_set) > 1
        # Videos get a share of the results, but never less than the user wants to download
        video_share = 2 * limit // 3 if topic.wants_video else limit // 5 if topic.studying else limit // 3
        video_cap = max(2, video_share, video_pool)
        if "video" in source_set and mixed:
            limit += max(0, video_cap - limit // 3)
        own_lang = next(iter(expanded), "EN")
        active_count = max(1, len(source_set))
        # Ask for twice as many as needed: off-topic results are dropped below
        per_bucket = 2 * max(2, (limit + active_count - 1) // active_count)

        tasks: list[Awaitable[list[RawCandidate]]] = []
        if "github" in source_set:
            tasks.append(search_github(client, self.cfg, expanded, limit=per_bucket, wave=wave))
        if "video" in source_set:
            tasks.append(search_youtube(client, self.cfg, expanded, limit=max(per_bucket, video_pool + 4), wave=wave))
        if "forum" in source_set:
            tasks.append(search_forums(
                client, self.cfg, expanded, limit=per_bucket, wave=wave, tech_communities=tech_communities
            ))
        if "paper" in source_set:
            tasks.append(search_papers(client, self.cfg, expanded, limit=per_bucket, wave=wave))
        if "article" in source_set:
            tasks.append(search_web_multilingual(client, self.cfg, expanded, limit=per_bucket + 2, wave=wave))

        batches = await asyncio.gather(*tasks, return_exceptions=True)

        extra_blocked = set(self.cfg.blocked_domains)
        allowed_langs = set(expanded)
        valid_batches = []
        for batch in batches:
            if isinstance(batch, list):
                relevant = [
                    c
                    for c in batch
                    if is_relevant(c, about, allowed_langs) and (tech_communities or not is_tech_community(c))
                ]
                # Pages with every essential word; the others only when there are none
                full = [c for c in relevant if on_topic(c, about.values()) >= 1]
                relevant = full or relevant
                # Everyday topics read best in the user's own language; technical ones are often better in English
                bonus = 0.5 if topic.everyday else 0.0
                relevant.sort(
                    key=lambda c: (c.type != "video" or is_named(c, about.values()), score(c, expanded) + bonus * (detect_lang(c.title) == own_lang)), reverse=True
                )
                if mixed and (topic.everyday or topic.studying) and relevant and relevant[0].type == "video":
                    relevant = relevant[:video_cap]
                if relevant:
                    valid_batches.append(relevant)
        # What the query is about goes first in every round
        lead = "video" if topic.wants_video else "paper" if topic.studying else None
        valid_batches.sort(key=lambda batch: batch[0].type != lead)
        # Keep room for the videos the user asked to download, whatever the other sources return
        found_videos = sum(len(batch) for batch in valid_batches if batch[0].type == "video")
        reserved = min(found_videos, max(video_pool, video_share if topic.wants_video else 0)) if mixed else 0
        others_left = limit - reserved
        candidates: list[RawCandidate] = []
        idx = 0
        while len(candidates) < limit and valid_batches:
            progressed = False
            for batch in valid_batches:
                if idx < len(batch):
                    c = batch[idx]
                    if c.type != "video" and others_left <= 0:
                        continue
                    if same_page(c.url) not in seen_urls and not _same_video(c, candidates) and is_safe_candidate(
                        c.url,
                        c.title,
                        c.snippet,
                        extra_blocked_domains=extra_blocked,
                        safe_search=self.cfg.safe_search,
                    ):
                        seen_urls.add(same_page(c.url))
                        candidates.append(c)
                        others_left -= c.type != "video"
                    progressed = True
                    if len(candidates) >= limit:
                        break
            if not progressed:
                break
            idx += 1
        return candidates

    async def _read(self, client: httpx.AsyncClient, cand: RawCandidate) -> None:
        """An article to its end; the first page is kept, because the links in it lead further."""
        hunt = self.hunt
        if not hunt or cand.extra.get("read"):
            return
        try:
            page = await asyncio.wait_for(read_whole(client, cand, hunt.visitor), READ_SECONDS)
        except (asyncio.TimeoutError, ValueError, LookupError):
            return
        if page:
            hunt.pages[cand.id] = page
        if len(cand.snippet) < 220 and (text := beginning(str(cand.extra.get("page_text") or ""))):
            cand.snippet = text

    async def _crawl_candidates(
        self,
        client: httpx.AsyncClient,
        translator: TranslatorSynthesizer,
        candidates: list[RawCandidate],
        req: CrawlRequest,
        send: EventEmitter,
        read_page: Callable[[RawCandidate], Awaitable[RawCandidate]] | None = None,
        progress: ProgressReporter | None = None,
    ) -> list[CrawlResult]:
        for cand in candidates:
            await send({
                "event": "node_discovered",
                "node": {
                    "id": cand.id,
                    "type": cand.type,
                    "lang": cand.lang,
                    "source": cand.source,
                    "url": cand.url,
                    "title": cand.title,
                    "wave": cand.wave,
                    "via": cand.extra.get("via"),
                    "anchor": cand.extra.get("anchor"),
                },
            })

        crawl_sem = asyncio.Semaphore(6)
        results: list[CrawlResult] = []
        lock = asyncio.Lock()
        wave = candidates[0].wave if candidates else 1
        if progress and candidates:
            await progress.report("read", 0, len(candidates), wave)

        async def _process(cand: RawCandidate) -> None:
            async with crawl_sem:
                await send({
                    "event": "node_crawling",
                    "id": cand.id,
                    "type": cand.type,
                    "lang": cand.lang,
                    "source": cand.source,
                    "wave": cand.wave,
                })

                enriched = cand
                if req.deep_crawl:
                    if read_page and cand.type != "video":
                        enriched = await read_page(cand)
                    elif cand.type == "github" and cand.source == "github.com":
                        enriched = await enrich_github_readme(client, self.cfg, cand)
                    elif cand.type == "video" and cand.source == "youtube.com":
                        enriched = await enrich_youtube_transcript(client, cand)
                    elif cand.type == "article" and self.hunt:
                        await self._read(client, cand)
                    elif cand.type in ("article", "forum") and len(cand.snippet) < 220:
                        excerpt = await fetch_page_excerpt(client, cand.url, max_chars=580)
                        if excerpt:
                            enriched.snippet = excerpt

                if enriched.type == "github":
                    t_title = enriched.title
                    t_snippet = await translator.translate_text(enriched.snippet, req.target_lang)
                else:
                    t_title, t_snippet = await translator.translate_pair(enriched.title, enriched.snippet, req.target_lang)

                highlights = extract_highlights(t_snippet or enriched.snippet, max_items=3)

                extra = dict(enriched.extra)
                if isinstance(extra.get("timestamps"), list) and extra["timestamps"]:
                    translated_ts = await asyncio.gather(
                        *(translator.translate_text(ts, req.target_lang) for ts in extra["timestamps"])
                    )
                    extra["timestamps"] = list(translated_ts)

                # The reader shows the text itself where it can be read as it is, and the translated description elsewhere
                excerpt = (t_snippet or enriched.snippet)[:520]
                own = beginning(str(extra.get("page_text") or "")[:8000], 1100)
                if len(own) > len(excerpt) and in_language(own, req.target_lang):
                    excerpt = own

                # Emit live reading snippet + highlights so the Live Reader spider can highlight lines!
                await send({
                    "event": "node_reading",
                    "id": enriched.id,
                    "source": enriched.source,
                    "lang": enriched.lang,
                    "title": t_title or enriched.title,
                    "excerpt": excerpt,
                    "highlights": highlights,
                    "wave": enriched.wave,
                })

                result = CrawlResult(
                    id=enriched.id,
                    type=enriched.type,
                    original_lang=enriched.lang,
                    target_lang=req.target_lang,
                    source=enriched.source,
                    url=enriched.url,
                    original_title=enriched.title,
                    original_snippet=enriched.snippet,
                    translated_title=t_title or enriched.title,
                    translated_snippet=t_snippet or enriched.snippet,
                    highlights=highlights,
                    wave=enriched.wave,
                    meta=enriched.meta,
                    extra=extra,
                )

                async with lock:
                    results.append(result)
                    if self.hunt:
                        self.hunt.got.append(result)

                await send({
                    "event": "node_captured",
                    "result": result.model_dump(exclude={"extra": {"page_text"}}),
                })
                if progress:
                    await progress.report("read", len(results), len(candidates), wave)
            await self._draw_map(translator, req, send)

        if self.hunt:
            self.hunt.order += [c.id for c in candidates]
        await asyncio.gather(*(_process(c) for c in candidates))
        # Pages finish in random order; restore the ranking so the best videos are the ones downloaded
        rank = {c.id: i for i, c in enumerate(candidates)}
        return sorted(results, key=lambda r: rank.get(r.id, len(rank)))
