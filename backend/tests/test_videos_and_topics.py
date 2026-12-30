"""Video limit, video detection, study queries and the 18+ switch."""

import asyncio

import pytest

from alispi import exporter
from alispi.config import RuntimeConfig
from alispi.engine import CrawlEngine
from alispi.models import CrawlRequest, CrawlResult, RawCandidate
from alispi.relevance import subject
from alispi.safety import check_query_safety, effective_safe_search, is_safe_candidate
from alispi.sources.browser import extract_page, normalize_video_url
from alispi.sources.fetcher import _is_direct_media
from alispi.topics import ALL_SOURCES, classify, fitting_sources


def _video(i: int) -> CrawlResult:
    return CrawlResult(
        id=f"v{i}", type="video", original_lang="RU", target_lang="ru", source="x", url=f"https://x.kz/{i}",
        original_title=f"t{i}", original_snippet="", translated_title=f"t{i}", translated_snippet="",
    )


@pytest.mark.parametrize(("limit", "broken", "started", "shown"), [(3, 0, 3, 0), (3, 2, 5, 0), (1, 0, 1, 0), (6, 2, 7, 2)])
def test_downloads_exactly_the_chosen_number(monkeypatch, tmp_path, limit, broken, started, shown) -> None:
    calls: list[str] = []
    parts: list[float] = []

    async def fake(url, target_dir, max_bytes, on_fraction, **_kwargs):
        calls.append(url)
        await on_fraction(0.5)
        await asyncio.sleep(0.01)
        return "error" if int(url.rsplit("/", 1)[1]) < broken else None

    async def on_video(done: int, total: int, part: float) -> None:
        parts.append(part)

    monkeypatch.setattr(exporter, "_download_video_mp4", fake)
    info = asyncio.run(
        exporter.export_crawl_to_folder(
            tmp_path, "q", "ru", {}, "s", [_video(i) for i in range(7)], max_video_downloads=limit, on_video=on_video
        )
    )
    assert info["videos_downloaded"] == min(limit, 7 - broken)
    assert len(calls) == started and len(info["video_failures"]) == shown
    assert parts == sorted(parts) and parts[-1] == 1.0


def test_cleanup_keeps_finished_videos() -> None:
    unfinished = ("a [x].mp4.part", "a [x].ytdl", "a [x].f137.mp4", "a [x].f251-1.webm", "a.mp4.part-Frag3")
    finished = ("Обзор Fuji X.f2 объектива [abc].mp4", "ok [x].mp4", "Node.f1 guide.mp4")
    assert all(exporter._LEFTOVER_RE.search(name) for name in unfinished)
    assert not any(exporter._LEFTOVER_RE.search(name) for name in finished)


def test_articles_and_music_are_not_videos() -> None:
    for url in (
        "https://lenta.ru/news/2026/12/30/koty/", "https://www.businessinsider.com/cats-2026-12",
        "https://soundcloud.com/user/track-name", "https://open.spotify.com/episode/4rOoJ6Egrf8K2IrywzwOMk",
        "https://www.nbcnews.com/science/cats-rcna1",
    ):
        assert normalize_video_url(url) is None, url
    for url in ("https://www.ted.com/talks/some_talk", "https://vimeo.com/123456", "https://rutube.ru/video/abc123/"):
        assert normalize_video_url(url), url
    assert _is_direct_media("https://cdn.site.kz/film.mp4")
    assert not _is_direct_media("http://127.0.0.1:8765/x.mp4") and not _is_direct_media("http://192.168.1.1/x.mp4")


def test_linked_videos_keep_their_own_titles() -> None:
    html = """<main><iframe src="//www.youtube.com/embed/dQw4w9WgXcQ"></iframe>
      <a href="https://vimeo.com/123456">Канал о крипте</a></main>"""
    assert extract_page(html)[1] == [
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ", ""), ("https://vimeo.com/123456", "Канал о крипте"),
    ]


def test_unrelated_videos_from_pages_are_dropped(monkeypatch) -> None:
    async def page_videos(client, url, limit, queries):
        return [("https://vimeo.com/1", "Ремонт двигателя BMW", url), ("https://vimeo.com/2", "Смешные котики", url)]

    monkeypatch.setattr("alispi.engine.fetch_page_videos", page_videos)
    page = _video(1).model_copy(update={"type": "article", "source": "site.kz"})
    engine = CrawlEngine(RuntimeConfig())
    found = asyncio.run(engine._extract_videos_from_articles(None, [page], 5, set(), {"RU": "котики", "EN": "kittens"}))
    assert [c.title for c in found] == ["Смешные котики"]


def test_study_crypto_and_video_queries() -> None:
    study = classify(["статьи про фотосинтез", "articles about photosynthesis"])
    assert study.studying and "paper" in fitting_sources(list(ALL_SOURCES), study)
    assert subject("articles about photosynthesis") == "photosynthesis"
    crypto = classify(["крипта прогноз", "crypto forecast"])
    assert crypto.everyday and not crypto.technical
    assert classify(["криптография на python"]).technical
    assert classify(["видео про котиков"]).wants_video and not classify(["котики"]).wants_video


def test_leading_source_follows_the_query(monkeypatch) -> None:
    import alispi.engine as eng

    def source(kind: str):
        async def find(*_a, **_k):
            return [
                RawCandidate(id=f"{kind}{i}", type=kind, lang="RU", source="x", url=f"https://{kind}.kz/{i}", title=f"Фотосинтез растений {i}")
                for i in range(12)
            ]
        return find

    for name, kind in (
        ("search_youtube", "video"), ("search_papers", "paper"), ("search_forums", "forum"), ("search_web_multilingual", "article"),
    ):
        monkeypatch.setattr(eng, name, source(kind))

    async def kinds(query: str, pool: int) -> list[str]:
        found = await CrawlEngine(RuntimeConfig())._discover_wave(None, {"RU": query}, list(ALL_SOURCES), 15, 1, set(), video_pool=pool)
        return [c.type for c in found]

    study = asyncio.run(kinds("статьи фотосинтез растений", 3))
    assert study[0] == "paper" and study.count("video") == 3
    video = asyncio.run(kinds("видео фотосинтез растений", 3))
    assert video[0] == "video" and video.count("video") > 5
    assert asyncio.run(kinds("видео фотосинтез растений", 12)).count("video") >= 10


def test_adult_content_is_opt_in_and_scoped() -> None:
    assert effective_safe_search("порно", "strict", allow_adult=False) == "strict"
    assert not check_query_safety("порно", "strict").allowed
    assert effective_safe_search("порно", "strict", allow_adult=True) == "off"
    # Unlocking does not change ordinary searches
    assert effective_safe_search("котики", "strict", allow_adult=True) == "strict"
    assert effective_safe_search("котики", "off", allow_adult=False) == "strict"


@pytest.mark.parametrize("query", ["порно школьницы", "porn teen", "порно 15 лет", "xxx hidden cam", "порно слив бывшей"])
def test_always_blocked_even_when_unlocked(query) -> None:
    assert not check_query_safety(query, "off").allowed


def test_results_in_adult_mode_are_screened() -> None:
    assert is_safe_candidate("https://site.example/video/1", "Couple, both 25", "", safe_search="off")
    assert not is_safe_candidate("https://site.example/video/school-girl-1", "Video", "", safe_search="off")
    assert not is_safe_candidate("https://site.example/video/1", "Leaked tape", "", safe_search="off")
    # Ordinary searches may of course mention children
    assert is_safe_candidate("https://site.example/kids", "Подарок ребёнку 7 лет", "", safe_search="strict")


def test_adult_query_needs_permission_from_the_app() -> None:
    resp = asyncio.run(CrawlEngine(RuntimeConfig(safe_search="strict")).run(CrawlRequest(query="порно", save_to_folder=False)))
    assert not resp.results and "18" in resp.summary
