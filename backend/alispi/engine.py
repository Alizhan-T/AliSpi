"""Async multilingual crawl orchestrator: 5 source categories, 2-wave Deep Research, live highlights & Q&A."""

from __future__ import annotations

import asyncio
import hashlib
from pathlib import Path
import time
import urllib.parse
import uuid
from collections.abc import Awaitable, Callable
from typing import Any

import httpx

from .config import RuntimeConfig
from .enrich import enrich_results
from .exporter import export_crawl_to_folder, site_of
from .models import AskResponse, CrawlRequest, CrawlResponse, CrawlResult, RawCandidate, TargetLang
from .relevance import detect_lang, is_relevant, resolve_languages, score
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

MAX_OTHER_VIDEOS = 20  # per round of search for replacements

EventEmitter = Callable[[dict[str, Any]], Awaitable[None]]


async def _noop_emit(_event: dict[str, Any]) -> None:
    return None


def same_page(url: str) -> str:
    """One spelling for addresses that lead to the same page: %D0… and Cyrillic, www, a trailing slash, #section."""
    parts = urllib.parse.urlsplit(url)
    query = f"?{parts.query}" if parts.query else ""
    return urllib.parse.unquote(f"{(parts.hostname or '').removeprefix('www.')}{parts.path.rstrip('/')}{query}")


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


class CrawlEngine:
    """Coordinates query fan-out, parallel multi-source discovery, Deep Research Wave-2, live highlights & synthesis."""

    def __init__(self, cfg: RuntimeConfig) -> None:
        self.cfg = cfg

    async def run(self, req: CrawlRequest, emit: EventEmitter | None = None) -> CrawlResponse:
        safe_search = effective_safe_search(req.query, self.cfg.safe_search, req.allow_adult)
        if safe_search != self.cfg.safe_search:
            return await CrawlEngine(self.cfg.model_copy(update={"safe_search": safe_search})).run(req, emit)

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
            progress = ProgressReporter(send, waves=2 if req.deep_research and not req.browser_mode else 1)

            # The word lists know Russian and English, so queries in other languages are judged by their translation
            english = await translator.translate_text(req.query, "EN")
            verdict = check_query_safety(english, safe_search=self.cfg.safe_search)
            if not verdict.allowed:
                return await _blocked(verdict)

            if req.browser_mode:
                return await self._run_browser(client, translator, req, send, session_id, started, progress)

            await progress.report("search")

            # 1. Expand query across requested languages in parallel
            await send({
                "event": "log",
                "message": (
                    f"Волна 1: перевожу запрос на {len(req.languages)} языков ({', '.join(req.languages)})..."
                    if req.target_lang == "ru"
                    else f"Wave 1: expanding query across {len(req.languages)} languages ({', '.join(req.languages)})..."
                ),
            })
            expanded = await translator.expand_queries(req.query, req.languages)
            await send({"event": "queries_expanded", "queries": expanded})

            seen_urls: set[str] = set()
            all_results: list[CrawlResult] = []
            waves_completed = 1
            followup_query = ""

            # 2. Wave 1 discovery + deep crawl
            wave1_limit = req.max_results if not req.deep_research else max(8, int(req.max_results * 0.65))
            wave1_candidates = await self._discover_wave(
                client=client,
                expanded=expanded,
                sources=req.sources,
                limit=wave1_limit,
                wave=1,
                seen_urls=seen_urls,
                video_pool=_video_pool(req),
            )
            wave1_results = await self._crawl_candidates(
                client=client,
                translator=translator,
                candidates=wave1_candidates,
                req=req,
                send=send,
                progress=progress,
            )
            all_results.extend(wave1_results)

            # 3. Optional Wave 2 (Deep Research multi-hop expansion!)
            if req.deep_research and wave1_results:
                followup_query = await translator.plan_followup_query(req.query, wave1_results)
                if followup_query and check_query_safety(followup_query, safe_search=self.cfg.safe_search).allowed:
                    waves_completed = 2
                    await progress.report("search", wave=2)
                    await send({
                        "event": "wave_started",
                        "wave": 2,
                        "query": followup_query,
                    })
                    await send({
                        "event": "log",
                        "message": (
                            f"Волна 2 (Deep Research): копаю глубже → «{followup_query}»"
                            if req.target_lang == "ru"
                            else f'Wave 2 (Deep Research): digging deeper → "{followup_query}"'
                        ),
                    })
                    w2_langs = list(expanded)[:4] or ["EN"]
                    w2_expanded = await translator.expand_queries(followup_query, w2_langs)
                    w2_limit = max(3, req.max_results - len(all_results))
                    wave2_candidates = await self._discover_wave(
                        client=client,
                        expanded=w2_expanded,
                        sources=req.sources,
                        limit=w2_limit,
                        wave=2,
                        seen_urls=seen_urls,
                    )
                    wave2_results = await self._crawl_candidates(
                        client=client,
                        translator=translator,
                        candidates=wave2_candidates,
                        req=req,
                        send=send,
                        progress=progress,
                    )
                    all_results.extend(wave2_results)

            # 3.5 If video results are scarce in normal mode, extract direct video links from captured web pages
            if "video" in req.sources and req.deep_crawl:
                # Gather extra backup candidates so blocked/failing hosts still leave enough downloadable videos
                pool_target = _video_pool(req)
                existing_videos = sum(r.type == "video" for r in all_results)
                if existing_videos < pool_target:
                    extra_vids = await self._extract_videos_from_articles(
                        client, all_results, needed=pool_target - existing_videos, seen_urls=seen_urls, expanded=expanded
                    )
                    if extra_vids:
                        all_results.extend(
                            await self._crawl_candidates(
                                client=client,
                                translator=translator,
                                candidates=extra_vids,
                                req=req,
                                send=send,
                            )
                        )

            return await self._finish(
                translator, req, send, session_id, started, expanded, all_results, waves_completed, followup_query, progress
            )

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
        return sorted(unique, key=lambda c: order[c.url])[:MAX_OTHER_VIDEOS]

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

        async with BrowserSession(self.cfg, _log, send) as browser:
            browser.confirm_age = req.allow_adult
            candidates = await browser.discover(
                req.query,
                max_pages=max_pages,
                max_videos=max_videos,
                on_progress=lambda done, total: progress.report("search", done, total),
            )
            results = await self._crawl_candidates(
                client, translator, candidates, req, send, read_page=browser.read, progress=progress
            )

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
        results += await self._crawl_candidates(client, translator, embedded, req, send)
        return await self._finish(
            translator, req, send, session_id, started, queries, results, 1, "", progress, browser.skipped_engines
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
                    download_videos=req.download_videos,
                    max_video_downloads=req.max_videos,
                    on_video=lambda done, total, part: progress.report("video", done, total, part=part),
                    more_videos=_more_videos,
                    enrich=lambda found, names, folders: enrich_results(
                        translator.client, self.cfg, found, names, folders, save_code=req.save_code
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
    ) -> list[RawCandidate]:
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
                    if is_relevant(c, expanded, allowed_langs) and (tech_communities or not is_tech_community(c))
                ]
                # Everyday topics read best in the user's own language; technical ones are often better in English
                bonus = 0.5 if topic.everyday else 0.0
                relevant.sort(key=lambda c: score(c, expanded) + bonus * (detect_lang(c.title) == own_lang), reverse=True)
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
                    if same_page(c.url) not in seen_urls and is_safe_candidate(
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

                # Emit live reading snippet + highlights so the Live Reader spider can highlight lines!
                await send({
                    "event": "node_reading",
                    "id": enriched.id,
                    "source": enriched.source,
                    "lang": enriched.lang,
                    "title": t_title or enriched.title,
                    "excerpt": (t_snippet or enriched.snippet)[:520],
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

                await send({
                    "event": "node_captured",
                    "result": result.model_dump(exclude={"extra": {"page_text"}}),
                })
                if progress:
                    await progress.report("read", len(results), len(candidates), wave)

        await asyncio.gather(*(_process(c) for c in candidates))
        # Pages finish in random order; restore the ranking so the best videos are the ones downloaded
        rank = {c.id: i for i, c in enumerate(candidates)}
        return sorted(results, key=lambda r: rank.get(r.id, len(rank)))
