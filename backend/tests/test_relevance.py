"""Results must match the query and its language."""

import asyncio

from alispi.config import RuntimeConfig
from alispi.engine import CrawlEngine
from alispi.models import CrawlRequest, RawCandidate
from alispi.relevance import coverage, is_relevant, resolve_languages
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
