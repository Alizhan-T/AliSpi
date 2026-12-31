"""Results must match the query and its language."""

import asyncio

from alispi.config import RuntimeConfig
from alispi.engine import CrawlEngine
from alispi.models import CrawlRequest, RawCandidate
from alispi.relevance import coverage, is_relevant, is_short_clip, resolve_languages, score, tidy_title
from alispi.sources.github import _simplified_queries


def _cand(title: str, snippet: str = "", lang: str = "EN") -> RawCandidate:
    return RawCandidate(id=title, type="video", lang=lang, source="x", url=f"https://x.kz/{abs(hash(title))}", title=title, snippet=snippet)


def test_languages_follow_the_query() -> None:
    assert resolve_languages("котики", ["AUTO"]) == ["RU", "EN"]
    assert resolve_languages("funny cats", []) == ["EN"]
    assert resolve_languages("котики", ["EN", "JA", "RU"]) == ["RU", "EN", "JA"]


def test_word_forms_match_and_other_topics_do_not() -> None:
    assert coverage("видео про котиков", "Смешные коты и котята") == 1
    assert coverage("рецепт хлеба на закваске", "Хлеб на ржаной закваске: рецепты") == 1
    queries = {"RU": "котики", "EN": "cats"}
    assert is_relevant(_cand("Funny cat compilation"), queries, {"RU", "EN"})
    assert not is_relevant(_cand("かわいい猫 cats"), queries, {"RU", "EN"})
    assert is_relevant(_cand("かわいい猫"), {**queries, "JA": "猫"}, {"RU", "EN", "JA"})
    assert not is_relevant(_cand("Ремонт двигателя BMW"), queries, {"RU", "EN"})


def test_long_github_queries_have_fallbacks() -> None:
    variants = _simplified_queries("Swift Metal particle compute shader tutorial")
    assert variants[-1] == "Swift Metal particle"


def test_russian_cats_do_not_bring_japanese_ones(monkeypatch) -> None:
    import alispi.engine as eng

    seen: dict[str, dict[str, str]] = {}

    async def videos(client, cfg, expanded, limit, wave):
        seen["queries"] = expanded
        return [_cand("日本の猫 面白い", lang="JA"), _cand("Обзор пылесоса", lang="RU"), _cand("Смешные котики 2026", lang="RU"), _cand("Cats being cats")]

    async def translate(self, text, target_lang, source_lang="auto"):
        return {"EN": "cats", "RU": "котики"}.get(target_lang, text) if text == "котики" else text

    monkeypatch.setattr(eng, "search_youtube", videos)
    monkeypatch.setattr("alispi.translator.TranslatorSynthesizer.translate_text", translate)
    req = CrawlRequest(query="котики", sources=["video"], save_to_folder=False, deep_crawl=False)
    resp = asyncio.run(CrawlEngine(RuntimeConfig()).run(req))
    assert list(seen["queries"]) == ["RU", "EN"]
    assert sorted(r.original_title for r in resp.results) == ["Cats being cats", "Смешные котики 2026"]


def _video(title: str, duration: str, url: str = "https://x.kz/v") -> RawCandidate:
    return RawCandidate(id=title + duration, type="video", lang="RU", source="x", url=url, title=title, extra={"duration": duration})


def test_full_videos_go_before_short_clips() -> None:
    assert [is_short_clip(_video("a", d)) for d in ("0:44", "00:00:29", "Shorts")] == [True] * 3
    assert [is_short_clip(_video("a", d)) for d in ("1:00", "12:05", "1:02:33", "Video", "", "0:00")] == [False] * 6
    assert is_short_clip(_video("a", "", "https://youtube.com/shorts/dQw4w9WgXcQ"))

    clip, full, weak = _video("Крипта прогноз", "0:44"), _video("Крипта прогноз", "12:05"), _video("Прогноз погоды", "12:05")
    query = {"RU": "крипта прогноз"}
    assert score(full, query) > score(clip, query)
    assert score(clip, {"RU": "крипта прогноз shorts"}) == score(full, {"RU": "крипта прогноз shorts"})
    assert score(clip, {"RU": "крипта прогноз биткоин"}) < score(full, {"RU": "крипта прогноз биткоин"})
    assert score(clip, query) > score(weak, query)  # a much better match still wins


def test_glued_titles_are_cut_after_the_first() -> None:
    glued = "How solar panels work - video DailymotionHow do solar panels work? - video DailymotionThe power of solar energy explained"
    assert tidy_title(glued) == "How solar panels work - video Dailymotion"
    capitals = "Photosynthesis | The Dr. Binocs Show | Learn Series For KidsPHOTOSYNTHESIS FOR KIDS AND TODDLER - Dailymotion"
    assert tidy_title(capitals) == "Photosynthesis | The Dr. Binocs Show | Learn Series For Kids"
    assert tidy_title("Photosynthesis - video DailymotionVideos") == "Photosynthesis - video Dailymotion"
    assert tidy_title("Как работает ГЭС") == "Как работает ГЭС"
    kept = "The complete history of YouTube and TikTok channels that changed the way people learn to code at home"
    assert tidy_title(kept) == kept
    assert len(tidy_title("слово " * 60)) <= 140
