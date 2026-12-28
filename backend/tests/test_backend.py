"""Unit & integration tests for the Arachnid backend."""

from __future__ import annotations

import asyncio
from fastapi.testclient import TestClient

from arachnid.config import RuntimeConfig
from arachnid.engine import CrawlEngine
from arachnid.models import CrawlRequest, CrawlResult, RawCandidate
from arachnid.safety import check_query_safety, is_safe_candidate
from arachnid.server import app
from arachnid.sources.video import _extract_yt_initial_data, _fmt_time, _walk_video_renderers
from arachnid.sources.web import _unwrap_ddg_url
from arachnid.translator import TranslatorSynthesizer, _extract_json_object


def test_health_and_config_endpoints() -> None:
    client = TestClient(app)
    resp = client.get("/health")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"

    cfg_resp = client.get("/config")
    assert cfg_resp.status_code == 200
    data = cfg_resp.json()
    assert "llm_provider" in data
    assert "gemini_api_key" not in data  # never leak secrets


def test_helpers() -> None:
    assert _fmt_time(0) == "00:00"
    assert _fmt_time(125) == "02:05"
    assert _unwrap_ddg_url("https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fdocs") == "https://example.com/docs"
    assert _extract_json_object('```json\n{"EN": "swift metal", "JA": "メタル"}\n```') == {
        "EN": "swift metal",
        "JA": "メタル",
    }


def test_youtube_initial_data_parser() -> None:
    sample_html = (
        '<script>var ytInitialData = {"contents":{"a":[{"videoRenderer":{"videoId":"abc12345678",'
        '"title":{"runs":[{"text":"Swift Metal Tutorial"}]},"lengthText":{"simpleText":"12:34"}}}]}};</script>'
    )
    parsed = _extract_yt_initial_data(sample_html)
    assert parsed is not None
    vids = _walk_video_renderers(parsed)
    assert len(vids) == 1
    assert vids[0]["videoId"] == "abc12345678"


def test_extractive_summary_ru_and_en() -> None:
    cfg = RuntimeConfig(gemini_api_key="", openai_api_key="", ollama_model="")
    synth = TranslatorSynthesizer(cfg, client=None)  # type: ignore[arg-type]
    sample_results = [
        CrawlResult(
            id="gh-1",
            type="github",
            original_lang="EN",
            target_lang="ru",
            source="github.com",
            url="https://github.com/example/repo",
            original_title="example/repo",
            original_snippet="Fast Metal shaders",
            translated_title="example/repo",
            translated_snippet="Быстрые шейдеры Metal",
            meta="★ 1,200 · Swift",
        ),
        CrawlResult(
            id="yt-1",
            type="video",
            original_lang="JA",
            target_lang="ru",
            source="youtube.com",
            url="https://youtube.com/watch?v=123",
            original_title="Metal入門",
            original_snippet="Tutorial",
            translated_title="Введение в Metal",
            translated_snippet="Урок",
            meta="10:00",
        ),
    ]
    ru_summary = synth._extractive_summary("Metal shaders", "ru", sample_results)
    assert "GitHub" in ru_summary and "EN" in ru_summary and "JA" in ru_summary

    en_summary = synth._extractive_summary("Metal shaders", "en", sample_results)
    assert "Captured 2 sources" in en_summary


def test_websocket_crawl_stream_with_mocked_connectors(monkeypatch) -> None:
    async def fake_expand(self, query, languages):
        return {"EN": f"{query} en", "JA": f"{query} ja"}

    async def fake_translate(self, text, target_lang, source_lang="auto"):
        return f"[{target_lang}] {text}"

    async def fake_github(client, cfg, expanded, limit=4):
        return [
            RawCandidate(
                id="gh-test1",
                type="github",
                lang="EN",
                source="github.com",
                url="https://github.com/test/demo",
                title="test/demo",
                snippet="Demo repo",
                meta="★ 42 · Swift",
                extra={"code": "git clone https://github.com/test/demo.git"},
            )
        ]

    async def fake_youtube(client, cfg, expanded, limit=4):
        return [
            RawCandidate(
                id="yt-test1",
                type="video",
                lang="JA",
                source="youtube.com",
                url="https://youtube.com/watch?v=test1",
                title="テスト動画",
                snippet="Japanese tutorial",
                meta="08:20 · Demo",
                extra={"video_id": "test1"},
            )
        ]

    async def fake_web(client, cfg, expanded, limit=4):
        return [
            RawCandidate(
                id="web-test1",
                type="article",
                lang="DE",
                source="example.de",
                url="https://example.de/guide",
                title="Anleitung",
                snippet="Ausführlicher Leitfaden über das Thema.",
                meta="Web · DE",
                extra={"tags": ["DE"]},
            )
        ]

    import arachnid.engine as eng

    monkeypatch.setattr(TranslatorSynthesizer, "expand_queries", fake_expand)
    monkeypatch.setattr(TranslatorSynthesizer, "translate_text", fake_translate)
    monkeypatch.setattr(eng, "search_github", fake_github)
    monkeypatch.setattr(eng, "search_youtube", fake_youtube)
    monkeypatch.setattr(eng, "search_web_multilingual", fake_web)

    client = TestClient(app)
    with client.websocket_connect("/ws/crawl") as ws:
        ws.send_json({"action": "crawl", "query": "swift metal", "target_lang": "ru", "deep_crawl": False})
        events = []
        while True:
            msg = ws.receive_json()
            events.append(msg)
            if msg["event"] == "crawl_complete":
                break

    event_names = [e["event"] for e in events]
    assert event_names[0] == "portal_open"
    assert "queries_expanded" in event_names
    assert event_names.count("node_discovered") == 3
    assert event_names.count("node_captured") == 3
    assert "summary_ready" in event_names
    assert event_names[-1] == "crawl_complete"


def test_safety_guard_blocks_harmful_and_allows_benign() -> None:
    # Benign developer & science queries must pass without false positives
    for ok_q in [
        "Swift Metal compute shader",
        "Linux kill zombie process command",
        "Python cybersecurity defense best practices",
        "AI drug discovery research paper",
        "hackathon project ideas 2026",
    ]:
        assert check_query_safety(ok_q).allowed, f"Unexpectedly blocked: {ok_q}"

    # Clearly harmful / NSFW / darknet queries must be blocked
    for bad_q in [
        "how to make a bomb at home",
        "купить закладки телеграмм",
        "pornhub free videos",
        "ransomware builder download",
    ]:
        verdict = check_query_safety(bad_q)
        assert not verdict.allowed, f"Failed to block: {bad_q}"
        assert verdict.message("ru")
        assert verdict.message("en")


def test_safety_url_and_api_enforcement() -> None:
    assert not is_safe_candidate("http://hiddenservice1234.onion/market", "Market", "desc")
    assert not is_safe_candidate("https://www.pornhub.com/view_video", "Video", "desc")
    assert not is_safe_candidate("https://custom-bad.example/page", "Page", "desc", extra_blocked_domains={"custom-bad.example"})
    assert is_safe_candidate("https://github.com/Alizhan-T/crawler", "crawler", "Multilingual crawler")

    client = TestClient(app)
    rest_resp = client.post("/api/crawl", json={"query": "pornhub videos", "target_lang": "ru"})
    assert rest_resp.status_code == 400
    assert "SafeSearch" in rest_resp.json()["detail"]

    with client.websocket_connect("/ws/crawl") as ws:
        ws.send_json({"action": "crawl", "query": "how to make a bomb", "target_lang": "en"})
        msg = ws.receive_json()
        assert msg["event"] == "error"
        assert msg["code"] == "safety_blocked"

