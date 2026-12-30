"""Everyday queries must not bring developer and research sources."""

import asyncio

import pytest

from alispi.config import RuntimeConfig
from alispi.engine import CrawlEngine
from alispi.models import CrawlRequest, RawCandidate
from alispi.topics import ALL_SOURCES, classify, fitting_sources


@pytest.mark.parametrize("queries", [
    ["котики", "kittens"],
    ["рецепт хлеба на закваске", "sourdough bread recipe"],
    ["куда поехать летом в Казахстане", "where to go in Kazakhstan in summer"],
    ["BMW M5 обзор", "BMW M5 review"],
    ["как выучить английский", "how to learn English"],
    ["новости Астаны", "Astana news"],
    ["iPhone 17 или Samsung", "iPhone 17 or Samsung"],
    ["футбол сегодня", "football today"],
    ["подарок маме", "gift for mom"],
    ["как убрать ржавчину", "how to remove rust"],
    ["пластиковые окна цена", "plastic windows price"],
    ["база отдыха у озера", "lake recreation center"],
    ["программа тренировок дома", "home workout program"],
    ["как экономить деньги", "how to save money"],
])
def test_everyday(queries) -> None:
    assert classify(queries).everyday
    assert fitting_sources(list(ALL_SOURCES), classify(queries)) == {"video", "forum", "article"}


@pytest.mark.parametrize("queries", [
    ["Swift Metal particle compute shader tutorial"],
    ["телеграм бот для посещаемости", "telegram attendance bot"],
    ["нейросети для начинающих", "neural networks for beginners"],
    ["как установить докер", "how to install docker"],
    ["C++ smart pointers"],
    ["язык программирования Rust", "Rust programming language"],
    ["Node.js streams"],
])
def test_technical(queries) -> None:
    assert classify(queries).technical
    assert fitting_sources(list(ALL_SOURCES), classify(queries)) == ALL_SOURCES


def test_scientific_and_hand_picked_sources() -> None:
    topic = classify(["лечение диабета", "diabetes treatment"])
    assert topic.scientific and not topic.technical
    assert fitting_sources(list(ALL_SOURCES), topic) == ALL_SOURCES - {"github"}
    assert fitting_sources(["paper", "video"], classify(["котики"])) == {"paper", "video"}


def test_cats_search_uses_ordinary_sites_and_russian_first(monkeypatch) -> None:
    import alispi.engine as eng

    def make(kind: str, title: str, url: str) -> RawCandidate:
        return RawCandidate(id=url, type=kind, lang="EN", source="x", url=url, title=title, snippet="")

    called: list[str] = []
    slow_ids: list[str] = []

    async def videos(*_a, **_k):
        english = [make("video", f"Cute kittens {i}", f"https://y.test/en{i}") for i in range(5)]
        return english + [make("video", f"Смешные котики {i}", f"https://y.test/ru{i}") for i in range(5)]

    async def web(*_a, **_k):
        return [make("article", "Котики на Хабре", "https://habr.com/ru/1")] + [
            make("article", f"Котики {i}", f"https://site.test/{i}") for i in range(12)
        ]

    async def forums(*_a, tech_communities=True, **_k):
        called.append(f"forums:{tech_communities}")
        return []

    async def forbidden(*_a, **_k):
        called.append("specialist")
        return []

    async def translate_pair(self, title, snippet, _target_lang):
        # The first results answer last, as slow sites do
        if title.endswith(" 0"):
            slow_ids.append(title)
            await asyncio.sleep(0.05)
        return title, snippet

    async def translate(self, text, target_lang, source_lang="auto"):
        return "kittens" if text == "котики" and target_lang == "EN" else text

    monkeypatch.setattr(eng, "search_youtube", videos)
    monkeypatch.setattr(eng, "search_web_multilingual", web)
    monkeypatch.setattr(eng, "search_forums", forums)
    monkeypatch.setattr(eng, "search_github", forbidden)
    monkeypatch.setattr(eng, "search_papers", forbidden)
    monkeypatch.setattr("alispi.translator.TranslatorSynthesizer.translate_text", translate)
    monkeypatch.setattr("alispi.translator.TranslatorSynthesizer.translate_pair", translate_pair)
    req = CrawlRequest(query="котики", save_to_folder=False, deep_crawl=False)
    resp = asyncio.run(CrawlEngine(RuntimeConfig()).run(req))

    assert called == ["forums:False"] and slow_ids
    titles = [r.original_title for r in resp.results if r.type == "video"]
    assert titles == [f"Смешные котики {i}" for i in range(5)]
    assert len(resp.results) == 15
    assert not any("habr.com" in r.url for r in resp.results)
