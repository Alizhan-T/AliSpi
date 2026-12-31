"""FastAPI + WebSocket server driving the macOS spider overlay, Knowledge Graph & Ask Results."""

from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect
from fastapi.middleware.trustedhost import TrustedHostMiddleware
from fastapi.responses import HTMLResponse, JSONResponse, Response

from . import __version__
from .config import ConfigUpdateRequest, RuntimeConfig, config
from .engine import Controls, CrawlEngine
from .models import AskRequest, AskResponse, CrawlRequest, CrawlResponse
from .safety import check_query_safety, effective_safe_search
from .sources.browser import AGE_GATE_JS, warm_up_video_sites
from .settings_store import PLAIN_FIELDS, load_settings, save_settings


@asynccontextmanager
async def _lifespan(_app: FastAPI):
    # In the background: macOS may show a keychain prompt, and /health must answer meanwhile
    background = [
        asyncio.create_task(asyncio.to_thread(load_settings, config)),
        asyncio.create_task(asyncio.to_thread(warm_up_video_sites)),
    ]
    yield
    for task in background:
        task.cancel()


app = FastAPI(
    lifespan=_lifespan,
    title="AliSpi Multilingual Crawler API",
    version=__version__,
    description="Open-source 10-language web, GitHub, video, forum & paper crawler with Deep Research and Ask Results.",
)

# Only local clients may talk to this API: it holds API keys and can open browser windows.
_LOCAL_HOSTS = ["127.0.0.1", "localhost", config.host]
_LOCAL_ORIGINS = {f"http://{host}:{config.port}" for host in _LOCAL_HOSTS}
app.add_middleware(TrustedHostMiddleware, allowed_hosts=_LOCAL_HOSTS)


def _is_foreign_origin(origin: str | None) -> bool:
    """Browsers always send Origin on cross-site requests; the native app does not need one."""
    return origin is not None and origin not in _LOCAL_ORIGINS


@app.middleware("http")
async def reject_foreign_origins(request: Request, call_next):
    if _is_foreign_origin(request.headers.get("origin")):
        return JSONResponse({"detail": "Foreign origin rejected"}, status_code=403)
    return await call_next(request)


@app.get("/", response_class=HTMLResponse)
async def root() -> str:
    return (
        "<html><body style='font-family:ui-monospace,monospace;background:#07090f;color:#e2e8f0;padding:32px'>"
        f"<h1>🕷️ AliSpi Crawler Backend v{__version__}</h1>"
        "<p>Status: <b style='color:#10b981'>running</b> · WebSocket: <code>ws://127.0.0.1:8765/ws/crawl</code> · "
        "REST docs: <a href='/docs' style='color:#38bdf8'>/docs</a></p>"
        "</body></html>"
    )


@app.get("/health")
async def health() -> dict:
    return {
        "status": "ok",
        "version": __version__,
        "llm_provider": config.active_llm_provider,
    }


@app.get("/age-gate.js")
async def age_gate() -> Response:
    """The same script for the Hunt view and Browser Mode."""
    return Response(AGE_GATE_JS, media_type="text/javascript")


@app.get("/config")
async def get_config() -> dict:
    return config.public_status()


@app.post("/config")
async def update_config(payload: ConfigUpdateRequest) -> dict:
    changes = {name: value.strip() for name, value in payload.model_dump(exclude_none=True).items()}
    defaults = RuntimeConfig.model_fields
    for name, value in changes.items():
        # Clearing an address or model name brings its default back; clearing a key removes it
        setattr(config, name, value or (defaults[name].get_default(call_default_factory=True) if name in PLAIN_FIELDS else ""))
    saved = await asyncio.to_thread(save_settings, changes)
    return {**config.public_status(), "settings_saved": saved}


@app.post("/api/crawl", response_model=CrawlResponse)
async def crawl_rest(req: CrawlRequest) -> CrawlResponse:
    mode = effective_safe_search(req.query, config.safe_search, req.allow_adult)
    verdict = check_query_safety(req.query, safe_search=mode)
    if not verdict.allowed:
        raise HTTPException(status_code=400, detail=verdict.message(req.target_lang))
    engine = CrawlEngine(config)
    return await engine.run(req)


@app.post("/api/ask", response_model=AskResponse)
async def ask_rest(req: AskRequest) -> AskResponse:
    verdict = check_query_safety(req.question, safe_search="off")
    if not verdict.allowed:
        raise HTTPException(status_code=400, detail=verdict.message(req.target_lang))
    engine = CrawlEngine(config)
    return await engine.ask(req.question, req.target_lang, session_id=req.session_id)


@app.websocket("/ws/crawl")
async def crawl_ws(ws: WebSocket) -> None:
    if _is_foreign_origin(ws.headers.get("origin")):
        await ws.close(code=1008)
        return
    await ws.accept()
    engine = CrawlEngine(config)
    current_task: asyncio.Task | None = None
    controls: Controls | None = None
    answers: set[asyncio.Task] = set()
    last_session_id = ""

    async def _answer(question: str, lang: str, sid: str) -> None:
        try:
            ans = await engine.ask(question, lang, session_id=sid)
            await ws.send_json({"event": "ask_answer", "payload": ans.model_dump()})
        except Exception as exc:
            try:
                await ws.send_json({"event": "error", "message": str(exc)})
            except Exception:
                pass  # the app has closed the connection

    try:
        while True:
            payload = await ws.receive_json()
            action = payload.get("action", "crawl")

            if action == "cancel":
                if current_task and not current_task.done():
                    current_task.cancel()
                await ws.send_json({"event": "cancelled"})
                continue

            if action == "enough":  # finish now and make the report from what is found
                if controls and current_task and not current_task.done():
                    controls.enough.set()
                    await ws.send_json({"event": "finishing"})
                continue

            if action in ("dig", "leave"):
                topic = " ".join(str(payload.get("topic", "")).split())[:80]
                if controls and topic and current_task and not current_task.done():
                    if action == "leave":
                        controls.unwanted.add(str(payload.get("id", ""))[:200])
                    elif controls.searching and controls.digs.qsize() < 3:
                        controls.digs.put_nowait(topic)
                continue

            if action == "ping":
                await ws.send_json({"event": "pong"})
                continue

            if action == "ask":
                question = str(payload.get("question", "")).strip()
                t_lang = payload.get("target_lang", config.default_target_lang)
                sid = str(payload.get("session_id", "") or last_session_id)
                if not question:
                    continue
                # In the background: an LLM may think for a long time, and "cancel" must work meanwhile
                answer = asyncio.create_task(_answer(question, t_lang, sid))
                answers.add(answer)
                answer.add_done_callback(answers.discard)
                continue

            if current_task and not current_task.done():
                current_task.cancel()

            try:
                req = CrawlRequest(
                    query=str(payload.get("query", "")).strip(),
                    target_lang=payload.get("target_lang", config.default_target_lang),
                    languages=payload.get("languages") or ["AUTO"],
                    sources=payload.get("sources") or ["github", "video", "forum", "paper", "article"],
                    max_results=int(payload.get("max_results", 15)),
                    deep_crawl=bool(payload.get("deep_crawl", True)),
                    deep_research=bool(payload.get("deep_research", False)),
                    save_to_folder=bool(payload.get("save_to_folder", True)),
                    download_videos=bool(payload.get("download_videos", True)),
                    save_code=bool(payload.get("save_code", True)),
                    browser_mode=bool(payload.get("browser_mode", False)),
                    max_videos=int(payload.get("max_videos", config.max_video_downloads)),
                    allow_adult=payload.get("allow_adult") is True,
                )
            except Exception as exc:
                await ws.send_json({"event": "error", "message": f"Invalid request: {exc}"})
                continue

            async def _emit(evt: dict) -> None:
                nonlocal last_session_id
                if evt.get("session_id"):
                    last_session_id = str(evt["session_id"])
                await ws.send_json(evt)

            controls = Controls()

            async def _run_crawl(req: CrawlRequest = req, mine: Controls = controls) -> None:
                try:
                    await engine.run(req, emit=_emit, controls=mine)
                except asyncio.CancelledError:
                    return
                except Exception as exc:
                    try:
                        await ws.send_json({"event": "error", "message": str(exc)})
                    except Exception:
                        pass

            current_task = asyncio.create_task(_run_crawl())
    except WebSocketDisconnect:
        pass
    finally:
        for task in (current_task, *answers):
            if task and not task.done():
                task.cancel()
