"""Going deeper: next pages, links on the subject, stopping by itself, the map of topics, "enough" and "not this"."""

from __future__ import annotations

import asyncio
import json

import httpx

from alispi import mindmap
from alispi.config import RuntimeConfig
from alispi.deeper import Knowledge, Link, Page, Visitor, follow, joined, links_on_subject, next_part, same_page, speaks_of
from alispi.engine import Controls, CrawlEngine
from alispi.enrich import read_whole
from alispi.exporter import export_crawl_to_folder
from alispi.models import CrawlRequest, CrawlResult, RawCandidate
from alispi.relevance import essentials, is_named, is_relevant, tidy_title
from alispi.translator import TranslatorSynthesizer

FIRST = "https://s.example/post/story"


def _pager(*links: str) -> str:
    return "<div class='pagination'>" + "".join(f"<a href='{link}'>x</a>" for link in links) + "</div>"


def test_next_page_is_the_same_article_with_the_next_number():
    for link in ("/post/story/2", "/post/story/page/2/", "/post/story?page=2", "/post/story-2", "/post/story/page-2"):
        assert next_part(_pager(link), FIRST, 2).endswith(link)
    assert not next_part(_pager("/post/other", "/post/story?page=3"), FIRST, 2)
    # "Next" on a blog is another article, and so may be an address that only looks like the second page
    assert not next_part("<a rel='next' href='/news/124'>Next</a>", "https://s.example/news/123", 2)
    assert not next_part("<p><a href='/post/story-2'>Another story</a></p>", FIRST, 2)


def test_links_are_taken_from_the_text_and_not_from_menus():
    html = """<nav><a href='/a'>Фотосинтез у растений</a></nav><article><p><a href='/b'>Фотосинтез у водорослей</a>
    <a href='/tag/x'>Фотосинтез и другое</a> <a href='/c'>Купить фотосинтез недорого</a> <a href='/d'>Ремонт квартир</a></p></article>"""
    links = links_on_subject(html, "https://s.example/x", ["фотосинтез"], Knowledge().words)
    assert [link.url for link in links] == ["https://s.example/b"]


def test_a_page_of_the_right_site_about_something_else_is_left_out():
    assert speaks_of("How common are black holes?", "Black holes are common. A black hole forms when a star dies.", ["how do black holes form"])
    assert not speaks_of("John, a list builder", "He sold telescopes and wrote lists for observers. " * 40, ["how do black holes form"])


def test_pages_of_one_article_are_joined_without_repeats():
    assert joined(["A long passage about leaves here.\n\nFirst.", "A long passage about leaves here.\n\nSecond."]) == (
        "A long passage about leaves here.\n\nFirst.\n\nSecond."
    )


def _site(pages: dict[str, str], asked: list[str] | None = None) -> httpx.AsyncClient:
    def _answer(request: httpx.Request) -> httpx.Response:
        if asked is not None:
            asked.append(request.url.path)
        page = pages.get(request.url.path)
        return httpx.Response(200 if page else 404, html=page or "") if not request.url.path.endswith(".txt") else httpx.Response(200, text=page or "")

    return httpx.AsyncClient(transport=httpx.MockTransport(_answer), follow_redirects=True)


def _article(title: str, sentences: list[str], links: str = "") -> str:
    body = "".join(f"<p>{s}</p>" for s in sentences)
    return f"<html><head><title>{title}</title></head><body><article><h1>{title}</h1>{body}{links}</article></body></html>"


def test_an_article_is_read_to_its_last_page(monkeypatch):
    monkeypatch.setattr("alispi.deeper.PAUSE", 0)
    part = lambda word: [f"{word} растений поглощает свет и помогает строить сахара, предложение номер {i} рассказывает об этом подробно." for i in range(12)]  # noqa: E731
    pages = {
        "/post/story": _article("Фотосинтез", part("Хлорофилл"), _pager("/post/story/2")),
        "/post/story/2": _article("Фотосинтез", part("Ксантофилл"), _pager("/post/story/2", "/post/story/3")),
        "/robots.txt": "User-agent: *\nDisallow: /post/story/3",
        "/post/story/3": _article("Фотосинтез", part("Каротин")),
    }

    async def _run() -> RawCandidate:
        async with _site(pages) as client:
            cand = RawCandidate(id="a", type="article", lang="RU", source="s", url=FIRST, title="Фотосинтез")
            await read_whole(client, cand, Visitor(client))
            return cand

    cand = asyncio.run(_run())
    assert "Хлорофилл" in cand.extra["page_text"] and "Ксантофилл" in cand.extra["page_text"]
    assert "Каротин" not in cand.extra["page_text"]  # closed by robots.txt
    assert cand.extra["parts"] == 2


def test_the_spider_stops_when_pages_only_repeat(monkeypatch):
    monkeypatch.setattr("alispi.deeper.PAUSE", 0)
    monkeypatch.setattr("alispi.deeper.MAX_PER_SITE", 99)
    monkeypatch.setattr("alispi.deeper.AT_ONCE", 1)
    text = "Photosynthesis chlorophyll carbon dioxide oxygen glucose sunlight thylakoid membrane enzyme leaves energy water " * 3
    links = "".join(f"<a href='https://site{i}.example/p'>photosynthesis page number {i}</a>" for i in range(15))
    opened: list[str] = []

    async def _take(page: Page, link: Link) -> str:
        opened.append(page.url)
        return text

    async def _run() -> str:
        async with _site({"/p": "<html><body>x</body></html>"}) as client:
            return await follow([Page("https://a.example/", f"<article>{links}</article>")], Knowledge(), ["photosynthesis"], Visitor(client), _take, lambda _l: True, set())

    assert asyncio.run(_run()) == "enough"
    assert 4 <= len(opened) < 8


def _result(id_: str, text: str, kind: str = "article") -> CrawlResult:
    return CrawlResult(
        id=id_, type=kind, original_lang="RU", target_lang="ru", source=f"{id_}.example", url=f"https://{id_}.example/", original_title="Фотосинтез",
        original_snippet=text, translated_title="Фотосинтез", translated_snippet=text, extra={"page_text": text},
    )


def test_topics_are_named_in_their_dictionary_form():
    found = [
        _result("a", "Без углекислого газа нет сахара. В цикле Кальвина строится сахар. Много углекислого газа в воздухе. Работа цикла Кальвина не требует света."),
        _result("b", "Лист берёт углекислый газ. После цикла Кальвина остаётся сахар. Избыток углекислого газа ускоряет рост. Циклу Кальвина нужна вода."),
        _result("c", "Реакции идут по циклу Кальвина. Растению нужен углекислый газ."),
    ]
    topics = {t.name: t for t in mindmap.topics(found, ["как работает фотосинтез"], "RU")}
    assert {"Углекислый газ", "Цикл Кальвина"} <= set(topics)
    assert sorted(topics["Цикл Кальвина"].ids) == ["a", "b", "c"]


def _offline(monkeypatch, found: list[RawCandidate], slow: float = 0) -> None:
    async def _discover(self, **kwargs):
        return [c for c in found if kwargs["wave"] == 1]

    async def _same(self, text, target_lang, source_lang="auto"):
        return text

    async def _read(self, client, cand):
        await asyncio.sleep(slow if cand.id != "a" else 0)
        cand.extra["read"] = True

    monkeypatch.setattr(CrawlEngine, "_discover_wave", _discover)
    monkeypatch.setattr(CrawlEngine, "_read", _read)
    monkeypatch.setattr(TranslatorSynthesizer, "translate_text", _same)


def _cands() -> list[RawCandidate]:
    texts = {
        "a": "Цикл Кальвина строит сахар. Цикл Кальвина в листе. Цикл Кальвина важен.",
        "b": "О цикле Кальвина. Цикл Кальвина и ферменты. Без цикла Кальвина нет сахара.",
        "c": "Искусственный лист работает. Искусственный лист дешевеет. Искусственный лист и энергия.",
        "d": "Про искусственный лист. Искусственный лист в городе. Искусственный лист и водород.",
    }
    return [
        RawCandidate(id=k, type="article", lang="RU", source=f"{k}.example", url=f"https://{k}.example/", title="Фотосинтез", snippet=v, extra={"page_text": v})
        for k, v in texts.items()
    ]


def test_enough_ends_the_search_with_a_report(monkeypatch, tmp_path):
    _offline(monkeypatch, _cands(), slow=60)
    controls = Controls()

    async def _run():
        async def _emit(event):
            if event["event"] == "node_captured":
                controls.enough.set()

        req = CrawlRequest(query="фотосинтез", sources=["article"], download_videos=False)
        return await asyncio.wait_for(CrawlEngine(RuntimeConfig(export_dir=str(tmp_path))).run(req, _emit, controls), 25)

    resp = asyncio.run(_run())
    assert [r.id for r in resp.results] == ["a"]
    assert list(tmp_path.rglob("Открой меня.html"))


def test_topics_the_user_does_not_want_leave_the_report(monkeypatch):
    _offline(monkeypatch, _cands())
    controls = Controls()
    maps: list[dict] = []

    async def _emit(event):
        if event["event"] == "map":
            maps.append(event)
            controls.unwanted |= {t["id"] for t in event["topics"] if t["name"] == "Искусственный лист"}

    req = CrawlRequest(query="фотосинтез", sources=["article"], save_to_folder=False)
    resp = asyncio.run(CrawlEngine(RuntimeConfig()).run(req, _emit, controls))
    assert json.dumps(maps, ensure_ascii=False).count("Цикл Кальвина")
    assert sorted(r.id for r in resp.results) == ["a", "b"]


def test_the_user_can_send_the_spider_to_a_topic(monkeypatch):
    asked: list[str] = []
    controls = Controls()
    controls.digs.put_nowait("цикл Кальвина")

    async def _discover(self, **kwargs):
        asked.append(kwargs["expanded"]["RU"])
        return [c for c in _cands() if c.id == ("b" if "Кальвина" in asked[-1] else "a")]

    _offline(monkeypatch, [])
    monkeypatch.setattr(CrawlEngine, "_discover_wave", _discover)
    req = CrawlRequest(query="статьи про фотосинтез", sources=["article"], save_to_folder=False)
    resp = asyncio.run(CrawlEngine(RuntimeConfig()).run(req, None, controls))
    assert "фотосинтез цикл Кальвина" in [q.replace("про ", "") for q in asked]
    assert sorted(r.id for r in resp.results) == ["a", "b"]


def test_enough_does_not_wait_for_videos(monkeypatch, tmp_path):
    async def _forever(*_args, **_kwargs):
        await asyncio.sleep(60)

    monkeypatch.setattr("alispi.exporter._download_video_mp4", _forever)

    async def _run():
        enough = asyncio.Event()
        asyncio.get_running_loop().call_later(0.2, enough.set)
        video = _result("v", "x", "video")
        return await asyncio.wait_for(
            export_crawl_to_folder(tmp_path, "q", "ru", {"RU": "q"}, "s", [video], more_videos=_forever, enough=enough), 5
        )

    assert (asyncio.run(_run()))["report_path"].endswith("Открой меня.html")


def test_addresses_of_one_page_look_the_same():
    assert same_page("https://www.s.example/a/#x") == same_page("https://s.example/a")


def test_invisible_letters_leave_titles():
    assert tidy_title("Чёрные дыры \u2800\u3164\u200b как они образуются") == "Чёрные дыры как они образуются"


def _page(title: str, text: str = "") -> RawCandidate:
    return RawCandidate(id=title, type="article", lang="EN", source="s", url="https://s.example/" + title, title=title, snippet=text)


def test_a_page_has_to_be_about_the_subject_itself():
    asked = {"RU": "как приготовить плов", "EN": "how to cook pilaf"}
    assert is_relevant(_page("Плов: 847 рецептов"), asked, set(asked))
    assert is_relevant(_page("Rice pilaf recipe"), asked, set(asked))
    assert not is_relevant(_page("Cook: definition and meaning"), asked, set(asked))
    cats = {"RU": "смешные котики", "EN": "funny cat video"}
    assert is_relevant(_page("Самые смешные кошки"), cats, set(cats))
    assert not is_relevant(_page("Funny GIFs"), cats, set(cats))
    assert not is_relevant(_page("Category of funny things"), cats, set(cats))
    assert essentials("machine learning in medicine scientific articles") == ("learning", "medicine")
    assert essentials("гта 6 дата выхода") == ("гта",)
    assert essentials("как похудеть") == ()  # nothing to demand: the usual rule decides


def test_a_site_that_does_not_answer_is_left_at_once(monkeypatch, tmp_path):
    from alispi import exporter

    assert exporter._classify_failure("ERROR: [youtube] x: Failed to extract any player response") == "limited"
    tried: list[str] = []

    async def _no(url, *_args, **_kwargs):
        tried.append(url)
        return "limited"

    monkeypatch.setattr(exporter, "_download_video_mp4", _no)
    videos = [_result(f"v{i}", "x", "video").model_copy(update={"url": f"https://www.youtube.com/watch?v={i}"}) for i in range(9)]
    asyncio.run(export_crawl_to_folder(tmp_path, "q", "ru", {"RU": "q"}, "s", videos, max_video_downloads=3))
    assert len(tried) <= 3


def test_a_video_with_another_title_is_a_spare_one_and_not_lost():
    asked = {"RU": "фильмы про космос"}
    video = _page("Интерстеллар: полная версия", "Фильм про космос смотреть онлайн").model_copy(update={"type": "video"})
    named = _page("Лучшие фильмы про космос").model_copy(update={"type": "video"})
    assert is_relevant(video, asked, {"RU"})
    assert is_named(named, asked.values()) and not is_named(video, asked.values())
