"""FastAPI + WebSocket server driving the native macOS spider overlay and REST clients."""

from __future__ import annotations

import asyncio
from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import HTMLResponse

from . import __version__
from .config import ConfigUpdateRequest, config
from .engine import CrawlEngine
from .models import CrawlRequest, CrawlResponse
from .safety import check_query_safety

app = FastAPI(
    title="Arachnid Multilingual Crawler API",
    version=__version__,
    description="Open-source multilingual web, GitHub & video crawler with real-time WebSocket event streaming.",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.get("/", response_class=HTMLResponse)
async def root() -> str:
    return (
        "<html><body style='font-family:system-ui;background:#0b0f17;color:#f1f5f9;padding:32px'>"
        "<h1>🕷️ Arachnid Crawler Backend</h1>"
        "<p>Status: <b>running</b> · WebSocket: <code>ws://127.0.0.1:8765/ws/crawl</code> · "
        "REST docs: <a href='/docs' style='color:#818cf8'>/docs</a></p>"
        "</body></html>"
    )


@app.get("/health")
async def health() -> dict:
    return {
        "status": "ok",
        "version": __version__,
        "llm_provider": config.active_llm_provider,
    }


@app.get("/config")
async def get_config() -> dict:
    return config.public_status()


@app.post("/config")
async def update_config(payload: ConfigUpdateRequest) -> dict:
    for field_name, val in payload.model_dump(exclude_none=True).items():
        setattr(config, field_name, val.strip() if isinstance(val, str) else val)
    return config.public_status()


@app.post("/api/crawl", response_model=CrawlResponse)
async def crawl_rest(req: CrawlRequest) -> CrawlResponse:
    verdict = check_query_safety(req.query)
    if not verdict.allowed:
        raise HTTPException(status_code=400, detail=verdict.message(req.target_lang))
    engine = CrawlEngine(config)
    return await engine.run(req)


@app.websocket("/ws/crawl")
async def crawl_ws(ws: WebSocket) -> None:
    await ws.accept()
    engine = CrawlEngine(config)
    current_task: asyncio.Task | None = None

    try:
        while True:
            payload = await ws.receive_json()
            action = payload.get("action", "crawl")

            if action == "cancel":
                if current_task and not current_task.done():
                    current_task.cancel()
                await ws.send_json({"event": "cancelled"})
                continue

            if action == "ping":
                await ws.send_json({"event": "pong"})
                continue

            # Cancel any previous in-flight crawl for this socket
            if current_task and not current_task.done():
                current_task.cancel()

            try:
                req = CrawlRequest(
                    query=str(payload.get("query", "")).strip(),
                    target_lang=payload.get("target_lang", config.default_target_lang),
                    languages=payload.get("languages") or config.default_languages,
                    sources=payload.get("sources") or ["github", "video", "article"],
                    max_results=int(payload.get("max_results", 12)),
                    deep_crawl=bool(payload.get("deep_crawl", True)),
                )
            except Exception as exc:
                await ws.send_json({"event": "error", "message": f"Invalid request: {exc}"})
                continue

            async def _emit(evt: dict) -> None:
                await ws.send_json(evt)

            async def _run_crawl() -> None:
                try:
                    await engine.run(req, emit=_emit)
                except asyncio.CancelledError:
                    return
                except Exception as exc:
                    try:
                        await ws.send_json({"event": "error", "message": str(exc)})
                    except Exception:
                        pass

            current_task = asyncio.create_task(_run_crawl())
    except WebSocketDisconnect:
        if current_task and not current_task.done():
            current_task.cancel()
    except Exception:
        if current_task and not current_task.done():
            current_task.cancel()
