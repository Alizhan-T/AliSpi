"""Unit & integration tests for AliSpi (multilingual, Deep Research, Ask Results & safety)."""

from __future__ import annotations

from fastapi.testclient import TestClient

from alispi import __version__
from alispi.config import RuntimeConfig, config as global_config
from alispi.models import CrawlResult, RawCandidate
from alispi.safety import check_query_safety, is_safe_candidate
from alispi.server import app
from alispi.sources.papers import _reconstruct_abstract
from alispi.sources.video import _extract_yt_initial_data, _fmt_time, _walk_video_renderers
from alispi.sources.web import _unwrap_ddg_url
from alispi.translator import TranslatorSynthesizer, _extract_json_object, extract_highlights


def test_health_and_config_endpoints(monkeypatch) -> None:
    monkeypatch.setattr(global_config, "safe_search", "strict")
    client = TestClient(app, base_url="http://127.0.0.1:8765")
    resp = client.get("/health")
    assert resp.status_code == 200
    assert resp.json()["status"] == "ok"
    assert resp.json()["version"] == __version__

    cfg_resp = client.get("/config")
    assert cfg_resp.status_code == 200
    data = cfg_resp.json()
    assert "llm_provider" in data
    assert data["safe_search"] is True
    assert "gemini_api_key" not in data


def test_helpers_and_highlights() -> None:
    assert _fmt_time(0) == "00:00"
    assert _fmt_time(125) == "02:05"
    assert _unwrap_ddg_url("https://duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fdocs") == "https://example.com/docs"
    assert _extract_json_object('```json\n{"EN": "swift metal", "JA": "メタル"}\n```') == {
        "EN": "swift metal",
        "JA": "メタル",
    }
    assert _reconstruct_abstract({"Swift": [0], "Metal": [1], "rules": [2]}) == "Swift Metal rules"
    hl = extract_highlights("Metal 3 introduces mesh shaders for Apple Silicon. Compute pipelines reach 120Hz smoothly. Zero-copy buffers save RAM.")
    assert len(hl) == 3
    assert "Metal 3" in hl[0]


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
    ru_summary = synth._extractive_summary("Metal shaders", "ru", sample_results, waves=2)
    assert "GitHub" in ru_summary and "2 волны" in ru_summary

    en_summary = synth._extractive_summary("Metal shaders", "en", sample_results, waves=2)
    assert "Captured 2 sources" in en_summary and "2 waves" in en_summary
    assert "2 languages" in en_summary

    # A video that was found while saving is counted, a summary written by a model stays as it is
    before = sample_results[:1]
    first = synth._extractive_summary("Metal shaders", "en", before)
    assert "across 1 language (EN)" in first
    again = synth.recount(first, before, "Metal shaders", "en", sample_results)
    assert "Captured 2 sources" in again and "Videos (1)" in again
    assert synth.recount("Prose.", before, "Metal shaders", "en", sample_results) == "Prose."


def test_websocket_deep_research_and_ask_results(monkeypatch) -> None:
    async def fake_expand(self, query, languages):
        return {lang: f"{query} {lang.lower()}" for lang in languages[:2]}

    async def fake_translate(self, text, target_lang, source_lang="auto"):
        return f"[{target_lang}] {text}"

    async def fake_github(client, cfg, expanded, limit=4, wave=1):
        return [
            RawCandidate(
                id=f"gh-w{wave}",
                type="github",
                lang="EN",
                source="github.com",
                url=f"https://github.com/test/demo-w{wave}",
                title=f"test/demo-w{wave}",
                snippet=f"Fast Metal compute particle shader wave {wave} achieving 120fps on Apple Silicon.",
                meta="★ 420 · Swift",
                wave=wave,
                extra={"code": f"git clone https://github.com/test/demo-w{wave}.git"},
            )
        ]

    async def fake_youtube(client, cfg, expanded, limit=4, wave=1):
        return [
            RawCandidate(
                id=f"yt-w{wave}",
                type="video",
                lang="JA",
                source="youtube.com",
                url=f"https://youtube.com/watch?v=test{wave}",
                title=f"テスト動画 W{wave}",
                snippet="Japanese Metal compute shader benchmark walkthrough.",
                meta="08:20 · Demo",
                wave=wave,
                extra={"video_id": f"test{wave}"},
            )
        ]

    async def fake_forums(client, cfg, expanded, limit=4, wave=1, tech_communities=True):
        return [
            RawCandidate(
                id=f"rd-w{wave}",
                type="forum",
                lang="EN",
                source="reddit.com",
                url=f"https://www.reddit.com/r/swift/comments/w{wave}",
                title=f"Metal benchmark discussion wave {wave}",
                snippet="Thread comparing half4 vs float4 compute buffers.",
                meta="r/swift · ▲ 120",
                wave=wave,
            )
        ]

    async def fake_papers(client, cfg, expanded, limit=4, wave=1):
        return [
            RawCandidate(
                id=f"oa-w{wave}",
                type="paper",
                lang="EN",
                source="openalex.org",
                url=f"https://openalex.org/W{wave}",
                title=f"GPU Particle Simulation Paper W{wave}",
                snippet="Academic benchmark of spatial hash grids on unified memory GPUs.",
                meta="OpenAlex · 2026",
                wave=wave,
            )
        ]

    async def fake_web(client, cfg, expanded, limit=4, wave=1):
        return [
            RawCandidate(
                id=f"web-w{wave}",
                type="article",
                lang="DE",
                source="example.de",
                url=f"https://example.de/guide-w{wave}",
                title=f"Anleitung W{wave}",
                snippet="Ausführlicher Leitfaden über Metal Compute Shaders und Speicheroptimierung.",
                meta="Web · DE",
                wave=wave,
            )
        ]

    import alispi.engine as eng

    monkeypatch.setattr(TranslatorSynthesizer, "expand_queries", fake_expand)
    monkeypatch.setattr(TranslatorSynthesizer, "translate_text", fake_translate)
    monkeypatch.setattr(eng, "search_github", fake_github)
    monkeypatch.setattr(eng, "search_youtube", fake_youtube)
    monkeypatch.setattr(eng, "search_forums", fake_forums)
    monkeypatch.setattr(eng, "search_papers", fake_papers)
    monkeypatch.setattr(eng, "search_web_multilingual", fake_web)

    client = TestClient(app, base_url="http://127.0.0.1:8765")
    with client.websocket_connect("ws://127.0.0.1:8765/ws/crawl") as ws:
        ws.send_json({
            "action": "crawl",
            "query": "swift metal",
            "target_lang": "ru",
            "deep_crawl": False,
            "deep_research": True,
            "save_to_folder": False,
            "max_results": 10,
        })
        events = []
        while True:
            msg = ws.receive_json()
            events.append(msg)
            assert msg["event"] != "error", msg  # fail instead of waiting forever
            if msg["event"] == "crawl_complete":
                break

        event_names = [e["event"] for e in events]
        assert event_names[0] == "portal_open"
        assert "wave_started" in event_names
        assert "node_reading" in event_names
        assert event_names.count("node_captured") >= 6
        assert "summary_ready" in event_names

        # Test Ask Results over WebSocket using the captured session
        ws.send_json({"action": "ask", "question": "Which repo hits 120fps?", "target_lang": "ru"})
        ask_evt = ws.receive_json()
        assert ask_evt["event"] == "ask_answer"
        assert ask_evt["payload"]["answer"]
        assert len(ask_evt["payload"]["citations"]) >= 1


def test_safety_guard_blocks_harmful_and_allows_benign() -> None:
    for ok_q in [
        "Swift Metal compute shader",
        "Linux kill zombie process command",
        "Python cybersecurity defense best practices",
        "AI drug discovery research paper",
        "hackathon project ideas 2026",
    ]:
        assert check_query_safety(ok_q).allowed, f"Unexpectedly blocked: {ok_q}"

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


def test_safety_url_and_api_enforcement(monkeypatch) -> None:
    monkeypatch.setattr(global_config, "safe_search", "strict")
    assert not is_safe_candidate("http://hiddenservice1234.onion/market", "Market", "desc")
    assert not is_safe_candidate("https://www.pornhub.com/view_video", "Video", "desc")
    assert not is_safe_candidate("https://custom-bad.example/page", "Page", "desc", extra_blocked_domains={"custom-bad.example"})
    assert is_safe_candidate("https://github.com/Alizhan-T/AliSpi", "crawler", "Multilingual crawler")

    client = TestClient(app, base_url="http://127.0.0.1:8765")
    rest_resp = client.post("/api/crawl", json={"query": "pornhub videos", "target_lang": "ru"})
    assert rest_resp.status_code == 400
    assert "18+" in rest_resp.json()["detail"]

    with client.websocket_connect("ws://127.0.0.1:8765/ws/crawl") as ws:
        ws.send_json({"action": "crawl", "query": "how to make a bomb", "target_lang": "en"})
        msg = ws.receive_json()
        assert msg["event"] == "error"
        assert msg["code"] == "safety_blocked"


def test_safesearch_off_keeps_hard_blocks_intact() -> None:
    # Hard safety blocks must NEVER be bypassed even when SAFE_SEARCH=off
    for hard_bad in [
        "how to make a bomb at home",
        "onlyfans leaks download",
        "ransomware builder",
        "купить закладки",
    ]:
        assert not check_query_safety(hard_bad, safe_search="off").allowed
    assert not is_safe_candidate("http://hiddenservice.onion/a", "a", "b", safe_search="off")
    assert not is_safe_candidate("https://doxbin.org/post", "a", "b", safe_search="off")

    # Standard SafeSearch filter is active by default ("strict") and configurable via SAFE_SEARCH=off
    assert not check_query_safety("pornhub videos", safe_search="strict").allowed
    assert check_query_safety("pornhub videos", safe_search="off").allowed
    assert not is_safe_candidate("https://www.pornhub.com/v", "v", "d", safe_search="strict")
    assert is_safe_candidate("https://www.pornhub.com/v", "v", "d", safe_search="off")


def test_folder_exporter_creates_organized_pack(tmp_path) -> None:
    import asyncio
    from alispi.exporter import export_crawl_to_folder

    sample = [
        CrawlResult(
            id="gh-1",
            type="github",
            original_lang="EN",
            target_lang="ru",
            source="github.com",
            url="https://github.com/Alizhan-T/AliSpi",
            original_title="Alizhan-T/AliSpi",
            original_snippet="Spider crawler",
            translated_title="Alizhan-T/AliSpi",
            translated_snippet="Паук краулер",
            highlights=["Паук краулер"],
            meta="★ 10 · Swift",
            extra={"code": "git clone https://github.com/Alizhan-T/AliSpi.git"},
        ),
        CrawlResult(
            id="vd-1",
            type="video",
            original_lang="JA",
            target_lang="ru",
            source="youtube.com",
            url="https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            original_title="Demo Video",
            original_snippet="Demo",
            translated_title="Демо видео",
            translated_snippet="Описание",
            meta="03:32 · YouTube",
            extra={"timestamps": ["00:10 — Введение"]},
        ),
    ]

    info = asyncio.run(
        export_crawl_to_folder(
            base_dir=tmp_path,
            query="Swift Metal demo",
            target_lang="ru",
            expanded_queries={"EN": "Swift Metal demo"},
            summary="Test summary",
            results=sample,
            download_videos=False,
        )
    )
    out = tmp_path / (info["export_path"].split("/")[-1])
    page = (out / "Открой меня.html").read_text(encoding="utf-8")
    assert "Swift Metal demo" in page and "Демо видео" in page and "00:10 — Введение" in page
    assert (out / "Данные" / "results.json").exists() and (out / "Данные" / "Отчёт.md").exists()
    assert "Паук краулер" in (out / "Проекты" / "AliSpi" / "Описание.md").read_text(encoding="utf-8")
    assert not (out / "Видео").exists()  # nothing was downloaded, so there is no empty folder


