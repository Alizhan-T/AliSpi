"""The page a search ends with, the facts about projects and the texts saved next to it."""

from __future__ import annotations

import asyncio
from datetime import date, datetime, timezone
from pathlib import Path

import httpx

from alispi import enrich, report
from alispi.config import RuntimeConfig
from alispi.engine import same_page
from alispi.models import CrawlResult
from alispi.sources.fetcher import refuse_local


def _result(kind: str, title: str, text: str, url: str, **extra) -> CrawlResult:
    return CrawlResult(
        id=url, type=kind, url=url, source=url, original_lang="RU", target_lang="ru", original_title=title, original_snippet=text,
        translated_title=title, translated_snippet=text, extra=extra,
    )


def _report(tmp_path: Path, results: list[CrawlResult], lang: str = "ru", **more) -> report.Report:
    return report.Report(folder=tmp_path, query="фотосинтез", lang=lang, results=results, expanded={"RU": "фотосинтез"}, today=date(2026, 12, 31), **more)


def test_main_points_are_whole_thoughts_in_the_right_language(tmp_path):
    results = [
        _result("article", "Вики", "x", "https://ru.wikipedia.org/wiki/A", page_text=(
            "Теперь исследователи проверили это предположение про фотосинтез и выяснили обратное.\n"
            "Фотосинтез — сложный химический процесс преобразования энергии света в энергию химических связей.\n")),
        _result("article", "РБК", "Dec 15, 2025 · Что такое фотосинтез и как он происходит в листьях растений .", "https://rbc.ru/1"),
        _result("paper", "Соя", "Ўсимликларда фотосинтетик фаолиятининг асосий кўрсаткичларидан бири барг юзасининг катталиги.", "https://doi.org/1"),
    ]
    points = report.main_points(_report(tmp_path, results))
    assert [text for text, _ in points] == ["Фотосинтез — сложный химический процесс преобразования энергии света в энергию химических связей."]


def test_descriptions_are_not_cut_in_the_middle_of_a_word(tmp_path):
    page = report.build(_report(tmp_path, [
        _result("video", "Видео", "Рассказ про фотосинтез у растений и водоро", "https://v.example/1"),
        _result("paper", "Статья", "Academic publication (2015, cited 26 times): Статья", "https://doi.org/2", cited=26),
    ]))
    assert "у растений и…" in page and "Academic publication" not in page and "Цитируется: 26" in page


def test_page_escapes_what_sites_wrote(tmp_path):
    page = report.build(_report(tmp_path, [_result("article", "<script>alert(1)</script>", "<img src=x onerror=alert(1)>", "javascript:alert(1)")]))
    assert "<script>alert" not in page and "<img src=x" not in page and 'href="javascript:' not in page


def test_untranslated_texts_are_admitted(tmp_path):
    text = "Open-source coding agents can be audited and hosted on your own machine without limits."
    assert "сервис перевода не ответил" in report.build(_report(tmp_path, [_result("article", "A", text, "https://a.example/1")]))
    assert "did not answer" not in report.build(_report(tmp_path, [_result("article", "A", text, "https://a.example/1")], lang="en"))


def test_readme_hints_join_commands_written_on_several_lines():
    hints = enrich.readme_hints("```sh\n$ docker run -d \\\n   -p 3000:3000 \\\n   me/app\npip install app\n```\nSet OPENAI_API_KEY first.")
    assert hints == {"install": ["docker run -d -p 3000:3000 me/app", "pip install app"], "keys": ["OPENAI_API_KEY"]}


def test_project_state_follows_the_last_change():
    now = datetime(2026, 12, 31, tzinfo=timezone.utc)
    states = [enrich.project_state({"pushed_at": d}, now) for d in ("2026-12-01T00:00:00Z", "2026-05-01T00:00:00Z", "2024-01-01T00:00:00Z", "")]
    assert states == ["alive", "slow", "abandoned", "unknown"]
    assert enrich.project_state({"pushed_at": "2026-12-01T00:00:00Z", "archived": True}, now) == "archived"


def test_finds_are_completed_and_one_broken_site_spoils_nothing(tmp_path):
    def answer(request: httpx.Request) -> httpx.Response:
        url = str(request.url)
        if "broken" in url:
            raise httpx.ConnectError("down")
        if "w/api.php" in url:
            return httpx.Response(200, json={"query": {"pages": {"1": {"extract": "Текст статьи.\n\n\n== Раздел ==\nЕщё."}}}})
        if url == "https://lib.example/paper":
            return httpx.Response(200, html='<meta name="citation_pdf_url" content="/files/a.pdf?x=1&amp;y=2">')
        if url == "https://lib.example/files/a.pdf?x=1&y=2":
            return httpx.Response(200, content=b"%PDF-1.7 text")
        if url.startswith("https://codeload.github.com/"):
            return httpx.Response(200, content=b"PK\x03\x04zip")
        return httpx.Response(404)

    wiki = _result("article", "Вики", "т", "https://ru.wikipedia.org/wiki/%D0%A4")
    paper = _result("paper", "Статья", "т", "https://lib.example/paper")
    small = _result("github", "me/small", "т", "https://github.com/me/small", pushed_at="2026-12-01T00:00:00Z", size_kb=100)
    large = _result("github", "me/large", "т", "https://github.com/me/large", pushed_at="2026-12-01T00:00:00Z", size_kb=900_000)
    broken = _result("article", "Нет", "т", "https://broken.example/")
    found = [wiki, paper, small, large, broken]
    folders = {k: tmp_path / k for k in ("github", "paper", "images")}

    async def _run() -> None:
        async with httpx.AsyncClient(transport=httpx.MockTransport(answer)) as client:
            await enrich.enrich_results(client, RuntimeConfig(), found, {r.id: r.original_title.split("/")[-1] for r in found}, folders)

    asyncio.run(_run())
    assert wiki.extra["page_text"] == "Текст статьи.\n\n\n## Раздел\nЕщё."
    assert paper.extra["pdf_file"].read_bytes().startswith(b"%PDF")
    assert small.extra["code_file"].name == "small.zip" and not large.extra.get("code_file") and large.extra["code_too_big"]
    page = report.build(_report(tmp_path, found))
    assert 'href="paper/' in page and "около 879 МБ" in page


def test_one_page_with_two_spellings_is_one_find():
    assert same_page("https://ru.wikipedia.org/wiki/Фото") == same_page("https://ru.wikipedia.org/wiki/%D0%A4%D0%BE%D1%82%D0%BE#x")
    assert same_page("https://www.a.example/x/") == same_page("https://a.example/x") != same_page("https://a.example/x?v=2")


def _translator(answer, **cfg):
    from alispi.translator import TranslatorSynthesizer

    client = httpx.AsyncClient(transport=httpx.MockTransport(answer))
    return TranslatorSynthesizer(RuntimeConfig(**cfg), client)


def test_title_and_description_are_translated_in_one_request():
    asked: list[str] = []

    def answer(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.params["q"])
        return httpx.Response(200, json=[[["Заголовок\n\n", "Title"], ["Описание.", "Text"]]])

    translator = _translator(answer)
    assert asyncio.run(translator.translate_pair("Title", "Text here", "ru")) == ("Заголовок", "Описание.")
    assert asyncio.run(translator.translate_pair("Уже по-русски", "И описание тоже", "ru")) == ("Уже по-русски", "И описание тоже")
    assert asked == ["Title\n\nText here"]


def test_translator_that_refuses_is_left_alone(monkeypatch):
    calls: list[int] = []

    def answer(_request: httpx.Request) -> httpx.Response:
        calls.append(1)
        return httpx.Response(429)

    async def _no_wait(_seconds: float) -> None: ...

    translator = _translator(answer)

    async def _run() -> list[tuple[str, str]]:
        return [await translator.translate_pair(f"Title {i}", f"Text {i}", "ru") for i in range(6)]

    monkeypatch.setattr("alispi.translator.asyncio.sleep", _no_wait)
    assert asyncio.run(_run())[5] == ("Title 5", "Text 5")
    assert len(calls) == 3


def test_project_card_reads_well(tmp_path):
    repo = _result("github", "me/leaf", "Интерактивная **2D-сцена** фотосинтеза.", "https://github.com/me/leaf", stars=3)
    git = _result("paper", "Git", "Платформа GitHub является самым распространённым хостингом проектов с открытым исходным кодом.", "https://arxiv.org/1")
    r = _report(tmp_path, [repo, git])
    r.query, r.expanded = "фотосинтез open source github", {}
    assert "3 звезды на GitHub" in report.build(r) and "**" not in report.build(r).split("<body>")[1].split("<script>")[0]
    assert report.main_points(r) == []


def test_stop_ends_the_saving_too(tmp_path):
    async def _slow(request: httpx.Request) -> httpx.Response:
        await asyncio.sleep(0.2)
        return httpx.Response(200, content=b"PK\x03\x04code")

    async def _run() -> None:
        async with httpx.AsyncClient(transport=httpx.MockTransport(_slow)) as client:
            find = _result("github", "a/b", "", "https://github.com/a/b", pushed_at="2026-01-01T00:00:00Z", size_kb=1)
            folders = {k: tmp_path / k for k in ("github", "paper", "article", "images")}
            saving = asyncio.create_task(enrich.enrich_results(client, RuntimeConfig(), [find], {find.id: "b"}, folders))
            await asyncio.sleep(0.05)
            saving.cancel()
            await asyncio.gather(saving, return_exceptions=True)
            await asyncio.sleep(1)

    asyncio.run(_run())
    assert not list(tmp_path.rglob("*.zip"))


def test_pages_cannot_send_us_to_local_addresses():
    asked: list[str] = []

    def _site(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.host)
        if request.url.path == "/moved":
            return httpx.Response(302, headers={"location": "http://192.168.1.1/reboot"})
        return httpx.Response(200, content=b"ok")

    async def _run() -> list[bytes]:
        async with httpx.AsyncClient(
            transport=httpx.MockTransport(_site), follow_redirects=True, event_hooks={"request": [refuse_local]}
        ) as client:
            got = [(await enrich._download(client, url, 100))[0] for url in (
                "http://127.0.0.1:631/x", "https://site.example/moved", "https://site.example/fine",
            )]
            await client.post("http://127.0.0.1:11434/api/chat")  # the user's own model still answers
            return got

    assert asyncio.run(_run()) == [b"", b"", b"ok"]
    assert asked == ["site.example", "site.example", "127.0.0.1"]


def test_commands_that_run_foreign_code_come_with_a_warning(tmp_path):
    def _card(command: str) -> str:
        find = _result("github", "a/b", "text", "https://github.com/a/b", install=[command])
        return report.build(report.Report(folder=tmp_path, query="b", lang="ru", results=[find], expanded={}))

    assert 'class="care"' in _card("curl -fsSL https://x.sh | bash")
    assert 'class="care"' not in _card("brew install b")
