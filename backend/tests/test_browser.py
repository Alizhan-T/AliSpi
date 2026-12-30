"""Browser Mode and local-API protection tests (search engines are replaced by a local fake site)."""

import asyncio
import base64
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from alispi.config import RuntimeConfig, config
from alispi.engine import CrawlEngine
from alispi.models import CrawlRequest
from alispi.server import app
from alispi.sources import browser as br
from alispi.translator import TranslatorSynthesizer

BASE = "http://127.0.0.1:8765"


def test_foreign_sites_cannot_use_local_api() -> None:
    client = TestClient(app, base_url=BASE)
    evil = {"Origin": "https://evil.example"}
    before = config.openai_base_url
    assert client.post("/config", headers=evil, json={"openai_base_url": "https://evil.example"}).status_code == 403
    assert config.openai_base_url == before
    with pytest.raises(WebSocketDisconnect), client.websocket_connect("ws://127.0.0.1:8765/ws/crawl", headers=evil) as ws:
        ws.receive_json()
    assert client.get("/config", headers={"Host": "evil.example"}).status_code == 400
    assert client.get("/config", headers={"Origin": BASE}).status_code == 200
    with client.websocket_connect("ws://127.0.0.1:8765/ws/crawl") as ws:
        ws.send_json({"action": "ping"})
        assert ws.receive_json()["event"] == "pong"


def test_result_url_cleanup_and_video_detection() -> None:
    token = base64.urlsafe_b64encode(b"https://site.kz/a?b=1").decode().rstrip("=")
    assert br.clean_result_url(f"https://www.bing.com/ck/a?p=1&u=a1{token}") == "https://site.kz/a?b=1"
    assert br.clean_result_url("https://www.google.com/url?q=https://habr.com/x%23top") == "https://habr.com/x"
    assert br.clean_result_url("https://yabs.yandex.ru/count/ad") is None
    assert br.clean_result_url("javascript:void(0)") is None
    assert br.normalize_video_url("https://www.youtube.com/embed/dQw4w9WgXcQ?rel=0") == "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
    assert br.normalize_video_url("https://habr.com/x") is None


class _FakeSite(BaseHTTPRequestHandler):
    def do_GET(self) -> None:
        host = f"http://127.0.0.1:{self.server.server_port}"
        if self.path.startswith("/sorry/"):  # simulates a person finishing the check after 2 seconds
            body = "<script>setTimeout(() => location.href = '/search?e=1', 2000)</script>"
        elif self.path.startswith("/search"):
            engine = self.path.split("e=")[1][0]
            links = "".join(f"<a class=r href='{host}/page/{engine}{i}'><h3>Страница {engine}{i}</h3></a>" for i in range(8))
            body = f"{links}<a class=r href='{host}/page/shared'><h3>Общая</h3></a>"
        else:
            text = f"Текст страницы {self.path}: достаточно длинный абзац о закваске, муке, воде и выпечке хлеба дома."
            body = f"<main><h1>Хлеб</h1><p id=a></p><iframe src='//www.youtube.com/embed/dQw4w9WgXcQ'></iframe></main><script>a.textContent='{text}'</script>"
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(f"<html><body>{body}</body></html>".encode())

    def log_message(self, *_args: object) -> None:
        pass


@pytest.mark.skipif(not br.find_browsers(), reason="no supported browser installed")
def test_browser_crawl_is_small_and_saves_text(monkeypatch, tmp_path) -> None:
    server = ThreadingHTTPServer(("127.0.0.1", 0), _FakeSite)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    host = f"http://127.0.0.1:{server.server_port}"
    monkeypatch.setattr(
        br,
        "ENGINES",
        (
            br.SearchEngine("One", host + "/sorry/?q={q}", "", "a.r:has(h3)", ("chrome",)),
            br.SearchEngine("Two", host + "/search?e=2&q={q}", "", "a.r:has(h3)", ("yandex",)),
        ),
    )
    monkeypatch.setattr(br, "YOUTUBE", br.SearchEngine("YouTube", host + "/page/none?{q}", "", "a.none", ("chrome",)))
    original_init = br.BrowserSession.__init__
    monkeypatch.setattr(br.BrowserSession, "__init__", lambda self, cfg, log, emit: original_init(self, cfg, log, emit, headless=True))

    async def same_text(self, text, target_lang, source_lang="auto"):
        return text

    async def no_transcript(client, cand):
        return cand

    monkeypatch.setattr(TranslatorSynthesizer, "translate_text", same_text)
    monkeypatch.setattr("alispi.engine.enrich_youtube_transcript", no_transcript)
    cfg = RuntimeConfig(export_dir=str(tmp_path / "out"), browser_profile_dir=str(tmp_path / "profiles"))
    events: list[dict] = []

    async def emit(event: dict) -> None:
        events.append(event)

    req = CrawlRequest(query="хлеб на закваске", browser_mode=True, max_results=4, download_videos=False)
    resp = asyncio.run(CrawlEngine(cfg).run(req, emit))
    server.shutdown()

    logs = [e["message"] for e in events if e["event"] == "log"]
    assert any("просит проверку" in line for line in logs), logs
    fractions = [e["fraction"] for e in events if e["event"] == "progress"]
    stages = [e["stage"] for e in events if e["event"] == "progress"]
    assert fractions == sorted(fractions) and fractions[-1] < 1
    assert list(dict.fromkeys(stages)) == ["search", "read", "summary", "save"]
    done = events[-1]
    assert done["event"] == "crawl_complete" and (done["pages"], done["videos"]) == (4, 1)
    assert done["skipped_sources"] == ["YouTube"] and not done["save_error"]
    names = [e["event"] for e in events]
    assert names.index("human_check") < names.index("human_check_done") < names.index("browsers_closed")
    assert next(e for e in events if e["event"] == "human_check")["browser"] == br._APPS[next(iter(br.find_browsers()))][0]
    assert sum(r.type == "article" for r in resp.results) == 4
    assert [r.url for r in resp.results if r.type == "video"] == ["https://www.youtube.com/watch?v=dQw4w9WgXcQ"]
    assert {r.meta for r in resp.results if r.type == "article"} == {"One", "Two"}
    captured = [e["result"] for e in events if e["event"] == "node_captured"]
    assert captured and all("page_text" not in c["extra"] for c in captured)
    notes = list((tmp_path / "out").glob("*/Статьи/*.md"))
    assert len(notes) == 4 and all("достаточно длинный абзац" in n.read_text() for n in notes)


def test_video_failures_are_reported(monkeypatch, tmp_path) -> None:
    from alispi import exporter
    from alispi.models import CrawlResult

    assert exporter._classify_failure("ERROR: This video is DRM protected") == "protected"
    assert exporter._classify_failure("ERROR: Private video. Sign in if you have access") == "login"

    async def fake_download(url, target_dir, max_bytes, on_fraction, **_kwargs):
        await on_fraction(0.5)
        return "no_space" if url.endswith("big") else None

    monkeypatch.setattr(exporter, "_download_video_mp4", fake_download)
    videos = [
        CrawlResult(
            id=name, type="video", original_lang="RU", target_lang="ru", source="x", url=f"https://x.kz/{name}",
            original_title=name, original_snippet="", translated_title=name, translated_snippet="",
        )
        for name in ("ok", "big")
    ]
    steps: list[tuple[int, int, float]] = []

    async def on_video(done: int, total: int, part: float) -> None:
        steps.append((done, total, part))

    info = asyncio.run(exporter.export_crawl_to_folder(tmp_path, "q", "ru", {}, "s", videos, on_video=on_video))
    assert info["videos_downloaded"] == 1
    assert info["video_failures"] == [{"title": "big", "url": "https://x.kz/big", "reason": "не хватает места на диске"}]
    assert steps[0] == (0, 2, 0.0) and steps[-1] == (1, 2, 1.0)  # one of two was saved
    assert [s[2] for s in steps] == sorted(s[2] for s in steps)
    assert exporter._progress_fraction("ALISPI_PROGRESS 50 NA 200.0") == 0.25
    assert exporter._progress_fraction("ALISPI_PROGRESS 50 NA NA") is None


@pytest.mark.skipif(not br.find_browsers(), reason="no supported browser installed")
def test_youtube_results_carry_their_length() -> None:
    from playwright.async_api import async_playwright

    def row(path: str, badge: str, title: str) -> str:
        return (
            f"<ytd-video-renderer><ytd-thumbnail><a href='https://www.youtube.com{path}'><span>{badge}</span></a></ytd-thumbnail>"
            f"<a id=video-title href='https://www.youtube.com{path}'>{title}</a></ytd-video-renderer>"
        )

    page_html = (
        row("/watch?v=aaaaaaaaaaa", "12:05", "Хлеб за 0:30") + row("/shorts/bbbbbbbbbbb", "SHORTS", "Хлеб")
        + row("/watch?v=ccccccccccc", "0:44", "Хлеб") + row("/watch?v=ddddddddddd", "", "Хлеб")
    )

    async def rows() -> list[list[str]]:
        async with async_playwright() as pw:
            browser = await pw.chromium.launch(executable_path=next(iter(br.find_browsers().values())), headless=True)
            page = await browser.new_page()
            await page.set_content(page_html)
            return await page.eval_on_selector_all(br.YOUTUBE.link_selector, br._READ_ROWS)

    found = [br._candidate(href, title, "YouTube", length) for href, title, length in asyncio.run(rows())]
    assert [c.extra.get("duration") for c in found] == ["12:05", "Shorts", "0:44", None]
    assert [c.meta for c in found] == ["YouTube · 12:05", "YouTube · Shorts", "YouTube · 0:44", "YouTube · video"]
