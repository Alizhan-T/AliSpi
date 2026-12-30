"""Problems found while reviewing 0.3.3: safety of translated queries, busy socket, orphaned processes, YouTube limits."""

import asyncio
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import httpx
import pytest
from fastapi.testclient import TestClient

from alispi import exporter
from alispi.config import RuntimeConfig
from alispi.engine import CrawlEngine
from alispi.models import AskResponse, CrawlRequest, CrawlResult
from alispi.server import app
from alispi.translator import TranslatorSynthesizer


@pytest.mark.parametrize("browser_mode", [False, True])
def test_translation_of_an_adult_query_is_checked_too(monkeypatch, browser_mode) -> None:
    """The word lists know Russian and English, so a query in another language is judged by its translation."""

    async def translate(self, text, target_lang, source_lang="auto"):
        return "porn teen" if target_lang.upper() == "EN" else text

    async def must_not_search(*_args, **_kwargs):
        raise AssertionError("the search must not start")

    monkeypatch.setattr(TranslatorSynthesizer, "translate_text", translate)
    monkeypatch.setattr(CrawlEngine, "_discover_wave", must_not_search)
    monkeypatch.setattr(CrawlEngine, "_run_browser", must_not_search)
    events: list[dict] = []

    async def emit(event: dict) -> None:
        events.append(event)

    req = CrawlRequest(query="porno xyz", allow_adult=True, browser_mode=browser_mode, save_to_folder=False)
    resp = asyncio.run(CrawlEngine(RuntimeConfig(safe_search="strict")).run(req, emit))
    assert not resp.results and events[-1].get("code") == "safety_blocked"


def test_search_can_be_stopped_while_an_answer_is_being_written(monkeypatch) -> None:
    async def slow_answer(self, question, target_lang, session_id=""):
        await asyncio.sleep(1.5)
        return AskResponse(question=question, answer="ok", citations=[], llm_provider="none")

    monkeypatch.setattr(CrawlEngine, "ask", slow_answer)
    with TestClient(app, base_url="http://127.0.0.1:8765").websocket_connect("ws://127.0.0.1:8765/ws/crawl") as ws:
        ws.send_json({"action": "ask", "question": "?", "target_lang": "ru"})
        ws.send_json({"action": "cancel"})
        assert ws.receive_json()["event"] == "cancelled"
        assert ws.receive_json()["event"] == "ask_answer"


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    stat = Path(f"/proc/{pid}/stat")
    return not stat.exists() or stat.read_text().rsplit(")", 1)[1].split()[0] != "Z"


def _wait(condition, seconds: float) -> bool:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if condition():
            return True
        time.sleep(0.1)
    return False


def test_backend_stops_when_the_app_is_killed(tmp_path) -> None:
    """Otherwise the old backend keeps the port and a newer app would talk to it."""
    backend = Path(__file__).parents[1]
    launcher = (
        "import os, subprocess, sys, time\n"
        "env = {**os.environ, 'ALISPI_PORT': '8799', 'ALISPI_PARENT_PID': str(os.getpid())}\n"
        f"p = subprocess.Popen([sys.executable, 'run_server.py'], cwd={str(backend)!r}, env=env)\n"
        "print(p.pid, flush=True)\n"
        "time.sleep(60)\n"
    )
    env = {**os.environ, "ALISPI_SETTINGS_FILE": str(tmp_path / "s.json")}
    parent = subprocess.Popen([sys.executable, "-c", launcher], stdout=subprocess.PIPE, text=True, env=env)
    assert parent.stdout
    pid = int(parent.stdout.readline())

    def healthy() -> bool:
        try:
            return httpx.get("http://127.0.0.1:8799/health", timeout=1).status_code == 200
        except httpx.HTTPError:
            return False

    try:
        assert _wait(healthy, 20)
        time.sleep(2.5)
        assert healthy(), "it must keep running while the app is alive"
        parent.kill()
        parent.wait()
        assert _wait(lambda: not _alive(pid), 15)
    finally:
        parent.kill()
        if _alive(pid):
            os.kill(pid, signal.SIGKILL)


def test_stopping_a_download_ends_its_helpers_and_removes_unfinished_files(monkeypatch, tmp_path) -> None:
    """yt-dlp starts ffmpeg, which used to go on working after the search was stopped."""
    pid_file = tmp_path / "helper.pid"
    fake = tmp_path / "python"
    fake.write_text(f'#!/bin/bash\nsleep 60 &\necho $! > "{pid_file}"\necho "{exporter.STARTED_MARK} x"\nwait\n')
    fake.chmod(0o755)
    monkeypatch.setattr(exporter.sys, "executable", str(fake))
    video = CrawlResult(
        id="v", type="video", original_lang="RU", target_lang="ru", source="x", url="https://x.kz/1",
        original_title="t", original_snippet="", translated_title="t", translated_snippet="",
    )

    async def scenario() -> None:
        task = asyncio.create_task(exporter.export_crawl_to_folder(tmp_path / "out", "q", "ru", {}, "s", [video]))
        while not (pid_file.exists() and pid_file.read_text().strip()):
            await asyncio.sleep(0.05)
        (tmp_path / "out" / "q" / "videos" / "a [x].mp4.part").write_text("")
        task.cancel()
        with pytest.raises(asyncio.CancelledError):
            await task

    asyncio.run(scenario())
    helper = int(pid_file.read_text())
    try:
        assert _wait(lambda: not _alive(helper), 3)
        assert not list((tmp_path / "out").rglob("*.part"))
    finally:
        if _alive(helper):
            os.kill(helper, signal.SIGKILL)


def test_youtube_limit_is_named_and_not_hammered(monkeypatch, tmp_path) -> None:
    assert exporter._classify_failure("ERROR: [youtube] x: Sign in to confirm you’re not a bot. Use --cookies") == "limited"
    assert exporter._classify_failure("ERROR: Sign in to confirm your age") == "login"
    calls: list[str] = []

    async def fake(url, *_args, **_kwargs):
        calls.append(url)
        return "limited" if "youtube" in url else None

    monkeypatch.setattr(exporter, "_download_video_mp4", fake)
    urls = [f"https://www.youtube.com/watch?v={i}" for i in range(6)] + ["https://vkvideo.ru/video-1_2"]
    videos = [
        CrawlResult(
            id=u, type="video", original_lang="RU", target_lang="ru", source="x", url=u,
            original_title=u, original_snippet="", translated_title=u, translated_snippet="",
        )
        for u in urls
    ]
    info = asyncio.run(exporter.export_crawl_to_folder(tmp_path, "q", "ru", {}, "s", videos, max_video_downloads=2))
    assert calls == [urls[0], urls[1], urls[-1]] and info["videos_downloaded"] == 1
    assert "временно ограничил" in info["video_failures"][0]["reason"]


def test_gemini_answer_has_room_after_thinking_and_the_key_stays_out_of_the_address() -> None:
    seen: list[httpx.Request] = []

    def reply(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(200, json={"candidates": [{"content": {"parts": [{"text": "ok"}]}}]})

    async def ask() -> str | None:
        async with httpx.AsyncClient(transport=httpx.MockTransport(reply)) as client:
            return await TranslatorSynthesizer(RuntimeConfig(gemini_api_key="secret"), client)._call_llm("q", max_tokens=48)

    assert asyncio.run(ask()) == "ok"
    assert "secret" not in str(seen[0].url) and seen[0].headers["x-goog-api-key"] == "secret"
    assert b'"maxOutputTokens":48' not in seen[0].content.replace(b" ", b"")


@pytest.mark.parametrize(
    ("message", "reason"),
    [
        ("ERROR: [x] 1: Unable to download webpage: [Errno 54] Connection reset by peer (caused by TransportError)", "unreachable"),
        ("ERROR: [x] 1: Unable to download webpage: Failed to resolve 'x.kz' ([Errno 8] nodename nor servname provided)", "unreachable"),
        ("ERROR: [x] 1: Unable to download webpage: Failed to perform, curl: (35) Recv failure", "unreachable"),
        ("ERROR: unable to download video data: HTTP Error 403: Forbidden", "forbidden"),
        ("ERROR: [x] 1: This video is not available in your country", "country"),
        ("ERROR: [x] 1: Unable to download webpage: HTTP Error 404: Not Found", "gone"),
        ("ERROR: [x] 1: Unable to extract title; please report this issue on https://github.com/yt-dlp", "changed"),
        ("ERROR: something else", "error"),
    ],
)
def test_failure_reason_says_what_happened(message, reason) -> None:
    assert exporter._classify_failure(message) == reason and reason in exporter.VIDEO_FAILURES
