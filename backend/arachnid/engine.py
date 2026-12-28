"""Async multilingual crawl orchestrator streaming real-time events to clients."""

from __future__ import annotations

import asyncio
import time
from collections.abc import Awaitable, Callable
from typing import Any

import httpx

from .config import RuntimeConfig
from .models import CrawlRequest, CrawlResponse, CrawlResult, RawCandidate
from .safety import check_query_safety, is_safe_candidate
from .sources.fetcher import fetch_page_excerpt
from .sources.github import enrich_github_readme, search_github
from .sources.video import enrich_youtube_transcript, search_youtube
from .sources.web import search_web_multilingual
from .translator import TranslatorSynthesizer

EventEmitter = Callable[[dict[str, Any]], Awaitable[None]]


async def _noop_emit(_event: dict[str, Any]) -> None:
    return None


class CrawlEngine:
    """Coordinates query fan-out, parallel discovery, deep extraction, translation, and synthesis."""

    def __init__(self, cfg: RuntimeConfig) -> None:
        self.cfg = cfg

    async def run(self, req: CrawlRequest, emit: EventEmitter | None = None) -> CrawlResponse:
        send = emit or _noop_emit
        started = time.perf_counter()

        # 0. Enforce content safety before opening portal or touching external networks
        verdict = check_query_safety(req.query)
        if not verdict.allowed:
            msg = verdict.message(req.target_lang)
            await send({"event": "error", "code": "safety_blocked", "message": msg})
            return CrawlResponse(
                query=req.query,
                target_lang=req.target_lang,
                expanded_queries={},
                summary=msg,
                llm_provider=self.cfg.active_llm_provider,
                elapsed_seconds=round(time.perf_counter() - started, 2),
                results=[],
            )

        await send({
            "event": "portal_open",
            "query": req.query,
            "target_lang": req.target_lang,
            "languages": req.languages,
            "llm_provider": self.cfg.active_llm_provider,
        })

        async with httpx.AsyncClient(follow_redirects=True, timeout=self.cfg.http_timeout) as client:
            translator = TranslatorSynthesizer(self.cfg, client)

            # 1. Expand query across requested languages in parallel
            await send({
                "event": "log",
                "message": (
                    f"Перевожу запрос на {len(req.languages)} языков ({', '.join(req.languages)})..."
                    if req.target_lang == "ru"
                    else f"Expanding query across {len(req.languages)} languages ({', '.join(req.languages)})..."
                ),
            })
            expanded = await translator.expand_queries(req.query, req.languages)
            await send({"event": "queries_expanded", "queries": expanded})

            # 2. Parallel discovery across GitHub, YouTube, and multilingual web
            source_set = set(req.sources)
            gh_limit = max(2, req.max_results // 3) if "github" in source_set else 0
            vid_limit = max(2, req.max_results // 3) if "video" in source_set else 0
            web_limit = max(3, req.max_results - gh_limit - vid_limit) if "article" in source_set else 0

            discovery_tasks: list[Awaitable[list[RawCandidate]]] = []
            if gh_limit:
                discovery_tasks.append(search_github(client, self.cfg, expanded, limit=gh_limit))
            if vid_limit:
                discovery_tasks.append(search_youtube(client, self.cfg, expanded, limit=vid_limit))
            if web_limit:
                discovery_tasks.append(search_web_multilingual(client, self.cfg, expanded, limit=web_limit))

            batches = await asyncio.gather(*discovery_tasks, return_exceptions=True)

            # Interleave discovered types and filter out any unsafe URLs/domains
            extra_blocked = set(self.cfg.blocked_domains)
            valid_batches = [b for b in batches if isinstance(b, list) and b]
            candidates: list[RawCandidate] = []
            seen_urls: set[str] = set()
            idx = 0
            while len(candidates) < req.max_results and valid_batches:
                progressed = False
                for batch in valid_batches:
                    if idx < len(batch):
                        c = batch[idx]
                        if c.url not in seen_urls and is_safe_candidate(
                            c.url, c.title, c.snippet, extra_blocked_domains=extra_blocked
                        ):
                            seen_urls.add(c.url)
                            candidates.append(c)
                        progressed = True
                        if len(candidates) >= req.max_results:
                            break
                if not progressed:
                    break
                idx += 1

            # Emit discovered nodes immediately so the macOS spider spawns them on screen!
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
                    },
                })

            # 3. Deep crawl, extract, and translate each candidate concurrently
            crawl_sem = asyncio.Semaphore(5)
            results: list[CrawlResult] = []
            results_lock = asyncio.Lock()

            async def _process(cand: RawCandidate) -> None:
                async with crawl_sem:
                    await send({
                        "event": "node_crawling",
                        "id": cand.id,
                        "type": cand.type,
                        "lang": cand.lang,
                        "source": cand.source,
                    })

                    enriched = cand
                    if req.deep_crawl:
                        if cand.type == "github":
                            enriched = await enrich_github_readme(client, self.cfg, cand)
                        elif cand.type == "video":
                            enriched = await enrich_youtube_transcript(client, cand)
                        elif cand.type == "article" and len(cand.snippet) < 160:
                            excerpt = await fetch_page_excerpt(client, cand.url)
                            if excerpt:
                                enriched.snippet = excerpt

                    if enriched.type == "github":
                        # Keep owner/repo slug verbatim; translate only description / README excerpt
                        t_title = enriched.title
                        t_snippet = await translator.translate_text(enriched.snippet, req.target_lang)
                    else:
                        t_title, t_snippet = await asyncio.gather(
                            translator.translate_text(enriched.title, req.target_lang),
                            translator.translate_text(enriched.snippet, req.target_lang),
                        )

                    # Translate video timestamps if extracted
                    extra = dict(enriched.extra)
                    if isinstance(extra.get("timestamps"), list) and extra["timestamps"]:
                        translated_ts = await asyncio.gather(
                            *(translator.translate_text(ts, req.target_lang) for ts in extra["timestamps"])
                        )
                        extra["timestamps"] = list(translated_ts)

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
                        meta=enriched.meta,
                        extra=extra,
                    )

                    async with results_lock:
                        results.append(result)

                    await send({
                        "event": "node_captured",
                        "result": result.model_dump(),
                    })

            await asyncio.gather(*(_process(c) for c in candidates))

            # 4. Synthesize cross-lingual summary
            summary = await translator.synthesize_summary(req.query, req.target_lang, results)
            elapsed = round(time.perf_counter() - started, 2)

            await send({
                "event": "summary_ready",
                "summary": summary,
                "llm_provider": self.cfg.active_llm_provider,
                "elapsed_seconds": elapsed,
            })

            await send({
                "event": "crawl_complete",
                "total": len(results),
                "elapsed_seconds": elapsed,
            })

            return CrawlResponse(
                query=req.query,
                target_lang=req.target_lang,
                expanded_queries=expanded,
                summary=summary,
                llm_provider=self.cfg.active_llm_provider,
                elapsed_seconds=elapsed,
                results=results,
            )
