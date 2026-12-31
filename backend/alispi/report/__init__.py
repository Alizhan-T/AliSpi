"""The page a search ends with: main points with their sources, projects, papers, articles and videos. Works offline."""

from __future__ import annotations

import os
import re
import urllib.parse
from dataclasses import dataclass, field
from datetime import date, datetime, timezone
from html import escape
from pathlib import Path

from ..enrich import project_state
from ..models import CrawlResult, TargetLang
from ..relevance import coverage, in_language
from . import citations

_HERE = Path(__file__).parent
_CSS = (_HERE / "report.css").read_text(encoding="utf-8")
_JS = (_HERE / "report.js").read_text(encoding="utf-8")
_SPIDER = (_HERE / "spider.svg").read_text(encoding="utf-8")

_NOISE = re.compile(
    r"подпи(?:ш|с)|смотри(?:те)? |куп(?:и|ить)|скид|реклам|cookie|subscribe|sign up|click|buy now|discount|watch (?:free|now)|войти|закладк|регистрац|log ?in|sign in|https?://|www\.|аннотация научной|делимся|узнайте|источник актуальных|see the complete|в этой статье|читайте|#\w+|©", re.I
)
_KINDS_RU = {"github": "Проекты", "paper": "Наука", "article": "Статьи", "video": "Видео", "forum": "Обсуждения"}
_KINDS_EN = {"github": "Projects", "paper": "Papers", "article": "Articles", "video": "Videos", "forum": "Discussions"}
_LICENSES_RU = {
    "free": "можно использовать свободно, с указанием автора",
    "share": "свободно, но свой код на его основе тоже придётся открыть",
    "none": "не указана: без разрешения автора использовать нельзя",
    "other": "свои условия, прочитай перед использованием",
}
_LICENSES_EN = {
    "free": "free to use with credit to the author",
    "share": "free, but work based on it must be open too",
    "none": "not stated: ask the author before using it",
    "other": "has its own terms, read them first",
}
_MONTHS_RU = "января февраля марта апреля мая июня июля августа сентября октября ноября декабря".split()
_MONTHS_EN = "January February March April May June July August September October November December".split()


@dataclass
class Report:
    folder: Path
    query: str
    lang: TargetLang
    results: list[CrawlResult]
    expanded: dict[str, str]
    summary: str = ""  # only when a language model wrote it
    failures: list[dict[str, str]] = field(default_factory=list)
    notes: dict[str, Path] = field(default_factory=dict)  # result id -> saved text
    today: date = field(default_factory=date.today)

    @property
    def ru(self) -> bool:
        return self.lang == "ru"

    def t(self, ru: str, en: str) -> str:
        return ru if self.ru else en


def build(report: Report) -> str:
    kinds = list(dict.fromkeys(r.type for r in report.results))
    number = {r.id: i for i, r in enumerate(report.results, start=1)}
    names = _KINDS_RU if report.ru else _KINDS_EN
    counts = {k: sum(r.type == k for r in report.results) for k in kinds}
    sections = "".join(
        f'<section class="kind" data-kind="{k}" id="{k}"><h2>{names[k]}</h2>{_RENDER[k](report, [r for r in report.results if r.type == k], number)}</section>'
        for k in kinds
    )
    filters = "".join(
        f'<button type="button" data-kind="{k}" aria-pressed="false">{names[k]} <span>{counts[k]}</span></button>' for k in kinds
    )
    t = report.t
    return f"""<!doctype html>
<html lang="{report.lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>{escape(report.query)}</title>
<style>{_CSS}</style>
</head>
<body>
<div class="thread" aria-hidden="true"><div class="spider">{_SPIDER}</div></div>
<header>
<h1>{escape(_capital(report.query))}</h1>
<p class="lead">{_lead(report, counts)}</p>
<div class="tools">
<label class="search"><span>{t("Найти в отчёте", "Search this report")}</span><input type="search" autocomplete="off"></label>
<button type="button" class="pdf">{t("Сохранить PDF", "Save as PDF")}</button>
</div>
<nav aria-label="{t("Что показать", "What to show")}">{filters}</nav>
</header>
<main>
{_main_points(report, number)}
{sections}
<p class="empty" hidden>{t("Ничего не нашлось. Попробуй другое слово.", "Nothing found. Try another word.")}</p>
</main>
{_footer(report)}
<script>{_JS}</script>
</body>
</html>
"""


# --- Parts -------------------------------------------------------------------------------------------------------------


def _capital(text: str) -> str:
    return text[:1].upper() + text[1:]


def _plural(n: int, one: str, few: str, many: str) -> str:
    if n % 10 == 1 and n % 100 != 11:
        return f"{n} {one}"
    return f"{n} {few}" if 2 <= n % 10 <= 4 and not 12 <= n % 100 <= 14 else f"{n} {many}"


def _lead(report: Report, counts: dict[str, int]) -> str:
    sites = len({_host(r.url) for r in report.results})
    saved = sum(bool(r.extra.get("video_file")) for r in report.results)
    pdfs = sum(bool(r.extra.get("pdf_file")) for r in report.results)
    code = sum(bool(r.extra.get("code_file")) for r in report.results)
    d = report.today
    if report.ru:
        kept = [
            *([_plural(saved, "видео", "видео", "видео")] if saved else []),
            *([_plural(pdfs, "PDF", "PDF", "PDF")] if pdfs else []),
            *([_plural(code, "архив с кодом", "архива с кодом", "архивов с кодом")] if code else []),
        ]
        lie = "лежит" if len(kept) == 1 and saved + pdfs + code == 1 else "лежат"
        tail = f" В папке {lie} {' и '.join([', '.join(kept[:-1]), kept[-1]] if len(kept) > 1 else kept)}." if kept else ""
        return (
            f"AliSpi нашёл {_plural(len(report.results), 'источник', 'источника', 'источников')} "
            f"на {_plural(sites, 'сайте', 'сайтах', 'сайтах')} {d.day} {_MONTHS_RU[d.month - 1]} {d.year} года.{tail}"
        )
    kept = [
        *([f"{saved} video{'s' * (saved != 1)}"] if saved else []),
        *([f"{pdfs} PDF{'s' * (pdfs != 1)}"] if pdfs else []),
        *([f"{code} code archive{'s' * (code != 1)}"] if code else []),
    ]
    tail = f" The folder also holds {' and '.join([', '.join(kept[:-1]), kept[-1]] if len(kept) > 1 else kept)}." if kept else ""
    return f"AliSpi found {len(report.results)} sources on {sites} sites on {_MONTHS_EN[d.month - 1]} {d.day}, {d.year}.{tail}"


def _main_points(report: Report, number: dict[str, int]) -> str:
    points = main_points(report)
    if not points and not report.summary:
        return ""
    items = "".join(
        f'<li>{escape(text)} <a class="ref" href="#s{number[r.id]}" title="{escape(r.translated_title)}">{escape(_host(r.url))}</a></li>' for text, r in points
    )
    prose = f'<p class="summary">{_with_refs(report)}</p>' if report.summary else ""
    return f'<section class="points"><h2>{report.t("Главное", "Main points")}</h2>{prose}<ul>{items}</ul></section>'


def _with_refs(report: Report) -> str:
    """Turns [3] in a model's summary into a link to the third source."""
    return re.sub(
        r"\[(\d{1,2})\]",
        lambda m: f'<a class="ref" href="#s{m[1]}">{m[1]}</a>' if 1 <= int(m[1]) <= len(report.results) else "",
        escape(report.summary),
    )


_DATE_FIRST = re.compile(r"^(?:[A-Za-z]{3,9}\.? \d{1,2}, \d{4}|\d{1,2} [а-яёa-z]{3,9}\.? \d{4}(?: г\.)?|\d+ \w+ (?:назад|ago))\s*[·—–-]*\s*", re.I)
# Sentences that make no sense without the one before, tell what the text is about instead of telling it, or only ask
_NOT_ALONE = re.compile(
    r"^(?:шаг \d+|step \d+|итак|значит|например|во-первых|сначала|затем|потом|thus|therefore|hence|first|second|finally|then|for example|теперь|это[тй]?|эти|та(?:кой|кая|кие|кже)|он[аои]?|но|а|и|однако|поэтому|при этом|кроме|здесь|мы|наш|что такое|как |почему|рассм[ао]тр\w*|обобщен\w*|(?:на|в) (?:рисунк|график|таблиц|диаграмм)\w*|"
    r"в (?:данной |этой |настоящей )?(?:стать|работ|обзор)\w*|the (?:chart|table|figure|graph)|based on|th(?:is|ese|at|ose|ey|en)|it|but|and|however|also|so|here|we|our|you|covers|what|how|why|in this)\b|\b(?:we|our|мы|наш\w*)\b",
    re.I,
)
_ADVERT = re.compile(r"^(?:купи|заказ|промокод|buy |get |смотрите |подпис|watch |subscribe|follow )", re.I)
_WHERE = re.compile(r"\b(?:github|gitlab|hugging ?face|open[- ]?source|репозитори\w*|(?:с )?открыт\w+ (?:исходн\w+ )?код\w*)\b", re.I)
_EXPLAINS = re.compile(r" [—–-] (?:это )?|\bявля|\bназыва|\b(?:is|are) (?:a|an|the)\b", re.I)


def _about(r: CrawlResult) -> str:
    """The description as whole words: search engines cut it at a fixed length."""
    own = r.original_snippet == r.translated_snippet
    text = _DATE_FIRST.sub("", re.sub(r"\s+", " ", str(r.extra.get("intro") or "") if own and r.extra.get("intro") else r.translated_snippet)).strip()
    if r.original_snippet.startswith("Academic publication ("):
        return ""  # the paper has no abstract, and its year and citations are shown anyway
    text = re.sub(r"\*\*|__(?=\S)|(?<=\S)__|`", "", text)
    if r.type == "video":
        text = re.sub(r"\s+", " ", re.sub(r"https?://\S+|(?<!\w)#[\w-]+", "", text)).strip(" .·-")
        if _ADVERT.search(text) or len(text) < 25:
            return ""
    text = re.sub(r"\s+([.,;:!?])(?=\s|$)", r"\1", text)
    if len(text) > 380:
        ends = [m.end() for m in re.finditer(r"[.!?](?=\s[A-ZА-ЯЁ«])", text[:380])]
        text = text[: ends[-1]] if ends and ends[-1] > 160 else text[:380]
    if text and not re.search(r"[.!?…»\")]$", text):
        text = re.sub(r"[\s,;:(«\"“–—-]+$", "", re.sub(r"\s*(?:https?:\S*|\S+)$", "", text) or text) + "…"
    return text


def main_points(report: Report, limit: int = 5) -> list[tuple[str, CrawlResult]]:
    """One telling sentence from each of the best sources, never two from one site."""
    points: list[tuple[str, CrawlResult]] = []
    sites: set[str] = set()
    for kind in ("article", "paper", "github", "forum"):
        for r in (r for r in report.results if r.type == kind):
            host = _host(r.url)
            if (host in sites and kind != "github") or len(points) >= limit:
                continue
            said = {text for text, _ in points}  # two sites may carry the same words
            if fitting := [s for s in telling_sentences(r, [report.query, *report.expanded.values()], report.lang) if s[1] not in said]:
                sites.add(host)
                points.append((max(fitting)[1], r))
    return points


def telling_sentences(r: CrawlResult, asked: list[str], lang: str, length: int = 5000) -> list[tuple[float, str]]:
    """Sentences of a find that make sense on their own and speak of what was asked, with their worth."""
    # Words about where to look say nothing about the subject
    queries = [_WHERE.sub(" ", q).strip() or q for q in asked]

    def _value(place: int, sentence: str) -> float:
        fit = max(coverage(q, sentence) for q in queries)
        return fit + 0.35 * bool(_EXPLAINS.search(sentence)) + min(len(sentence), 180) / 900 - min(place, 12) * 0.03 + 0.2 * (place == 0)

    page = str(r.extra.get("page_text") or "")[:length]
    text = page if r.type == "article" and page and in_language(page, lang) else _about(r)
    sentences = [
        _DATE_FIRST.sub("", re.sub(r"\*\*|__|`|\[\d+\]", "", s).strip(" ·–—-*"))
        for line in text.splitlines() if not line.startswith(("#", "|"))
        for s in re.split(r"(?<=[.!?])\s+(?=[A-ZА-ЯЁ«\"(])", line)
    ]
    return [
        (_value(i, s), s) for i, s in enumerate(sentences)
        if 50 <= len(s) <= 320 and s.endswith((".", "!", ".)")) and not s.endswith("..") and not s[0].islower() and not re.search(r"##| // |[*<>\\]", s) and not re.match(r"(?:шаг|step) ?\d", s, re.I) and not re.search(r"(?:шаг|step) ?\d+\W*$", s, re.I) and max(coverage(q, s) for q in queries) > 0 and not _NOISE.search(s) and not _NOT_ALONE.search(s)
        and (in_language(s, lang) or r.original_snippet == r.translated_snippet and s.isascii())
    ]


def _untranslated(report: Report) -> bool:
    return any(len(r.translated_snippet) > 60 and not in_language(r.translated_snippet, report.lang) for r in report.results)


def _host(url: str) -> str:
    return (urllib.parse.urlparse(url).hostname or "").removeprefix("www.")


def _href(report: Report, target: Path | str | None) -> str:
    """A link to a saved file relative to the page, or a web address. Anything else is dropped."""
    if isinstance(target, Path):
        return urllib.parse.quote(os.path.relpath(target, report.folder))
    return escape(target, quote=True) if target and str(target).startswith(("http://", "https://")) else ""


def _passage(r: CrawlResult) -> str:
    """The text the find was taken for, as it stands on the site: the app shows that place when the link is opened."""
    text = re.sub(r"\s+", " ", re.sub(r"\*\*|__|`", "", _DATE_FIRST.sub("", r.original_snippet))).strip()
    if text.startswith("Academic publication ("):
        return ""
    return f' data-passage="{escape(text[:300], quote=True)}"' if text else ""


def _links(report: Report, *pairs: tuple[Path | str | None, str], about: CrawlResult | None = None) -> str:
    made = [
        f'<a href="{href}"{_passage(about) if about and isinstance(target, str) else ""}>{escape(text)}</a>' for target, text in pairs if (href := _href(report, target))
    ]
    return f'<p class="links">{"".join(made)}</p>' if made else ""


def _item(r: CrawlResult, number: dict[str, int], title: str, byline: str, body: str, look: str = "") -> str:
    return (
        f'<article class="find {look}" id="s{number[r.id]}"><h3>{title}</h3>'
        f'{f"""<p class="by">{byline}</p>""" if byline else ""}{body}</article>'
    )


def _text(r: CrawlResult) -> str:
    about = _about(r)
    return f"<p>{escape(about)}</p>" if about else ""


def _title(report: Report, r: CrawlResult) -> str:
    text = escape(r.translated_title)
    href = _href(report, r.url)
    return f'<a href="{href}"{_passage(r)}>{text}</a>' if href else text


# --- Projects ----------------------------------------------------------------------------------------------------------


def _count(report: Report, n: int) -> str:
    if n < 1000:
        return str(n)
    value = f"{n / 1000:.1f}".removesuffix(".0") if n < 100_000 else f"{n / 1000:.0f}"
    return f"{value.replace('.', ',')} тыс." if report.ru else f"{value}k"


def _ago(report: Report, moment: str) -> str:
    try:
        then = datetime.fromisoformat(moment.replace("Z", "+00:00"))
    except ValueError:
        return ""
    if then.tzinfo is None:
        then = then.replace(tzinfo=timezone.utc)
    days = max(0, (datetime.combine(report.today, datetime.max.time(), timezone.utc) - then).days)
    if days < 1:
        return report.t("сегодня", "today")
    if days < 31:
        return f"{_plural(days, 'день', 'дня', 'дней')} назад" if report.ru else f"{days} day{'s' * (days != 1)} ago"
    if days < 365:
        months = max(1, round(days / 30.4))
        return f"{_plural(months, 'месяц', 'месяца', 'месяцев')} назад" if report.ru else f"{months} month{'s' * (months != 1)} ago"
    years = days // 365
    return f"{_plural(years, 'год', 'года', 'лет')} назад" if report.ru else f"{years} year{'s' * (years != 1)} ago"


_STATES = {
    "alive": ("развивается", "active"),
    "slow": ("обновляется редко", "rarely updated"),
    "abandoned": ("похоже, заброшен", "looks abandoned"),
    "archived": ("закрыт автором", "archived by its author"),
    "unknown": ("неизвестно", "unknown"),
}


def state_text(lang: TargetLang, state: str) -> str:
    return _STATES[state][0 if lang == "ru" else 1]


def _license(report: Report, spdx: str) -> str:
    low = spdx.lower()
    kind = (
        "none" if not low
        else "share" if low.startswith(("gpl", "agpl", "lgpl", "mpl", "cc-by-sa"))
        else "free" if low.startswith(("mit", "apache", "bsd", "isc", "unlicense", "cc0", "cc-by-4", "0bsd", "zlib"))
        else "other"
    )
    text = (_LICENSES_RU if report.ru else _LICENSES_EN)[kind]
    name = "" if low in ("", "noassertion", "other") else f"{escape(spdx.upper() if len(spdx) < 5 else spdx)}: "
    return f"{name}{text}"


def _projects(report: Report, items: list[CrawlResult], number: dict[str, int]) -> str:
    t = report.t
    repos = [r for r in items if r.extra.get("pushed_at") and "stars" in r.extra]
    table = ""
    if len(repos) > 1:
        rows = "".join(
            f'<tr><th scope="row"><a href="#s{number[r.id]}">{escape(r.original_title.split("/")[-1])}</a></th>'
            f'<td class="{project_state(r.extra)}">{_STATES[project_state(r.extra)][0 if report.ru else 1]}, {_ago(report, r.extra["pushed_at"])}</td>'
            f'<td>{_count(report, r.extra["stars"])}</td><td>{escape(r.extra.get("language") or "")}</td>'
            f'<td>{escape(r.extra.get("license") or t("нет", "none")).replace("NOASSERTION", t("своя", "own"))}</td></tr>'
            for r in sorted(repos, key=lambda r: -r.extra["stars"])
        )
        table = (
            f'<div class="wide"><table><thead><tr><th>{t("Проект", "Project")}</th><th>{t("Состояние", "State")}</th><th>{t("Звёзды", "Stars")}</th><th>{t("Язык", "Language")}</th>'
            f'<th>{t("Лицензия", "License")}</th></tr></thead><tbody>{rows}</tbody></table></div>'
        )
    return table + "".join(_project(report, r, number) for r in sorted(items, key=lambda r: -int(r.extra.get("stars") or 0)))


_RUNS_AT_ONCE = re.compile(r"\|\s*(?:sudo )?(?:ba|z)?sh\b")


def _project(report: Report, r: CrawlResult, number: dict[str, int]) -> str:
    t, x = report.t, r.extra
    facts: list[tuple[str, str]] = []
    if x.get("task") or x.get("parameters"):
        size = f"{x['parameters'] / 1e9:.1f}".rstrip("0").rstrip(".").replace(".", "," if report.ru else ".") if x.get("parameters") else ""
        if size:
            facts.append((t("Размер", "Size"), t(f"{size} млрд параметров", f"{size}B parameters") + (f", {x['bytes'] / 1e9:.0f} {t('ГБ', 'GB')}" if x.get("bytes") else "")))
    if "license" in x:
        facts.append((t("Лицензия", "License"), _license(report, str(x["license"]))))
    if x.get("pushed_at"):
        facts.append((t("Последнее изменение", "Last change"), _ago(report, str(x["pushed_at"]))))
    if x.get("keys"):
        facts.append((t("Понадобятся ключи", "Keys it asks for"), ", ".join(f"<code>{escape(k)}</code>" for k in x["keys"])))
    if x.get("code_too_big"):
        facts.append((t("Код", "Code"), t(f"не сохранён, проект большой: около {x['size_kb'] / 1024:.0f} МБ", f"not saved, the project is large: about {x['size_kb'] / 1024:.0f} MB")))
    details = "".join(f"<div><dt>{name}</dt><dd>{value}</dd></div>" for name, value in facts)
    install = x.get("install") or ([x["code"]] if x.get("code") else [])
    commands = (
        f'<div class="install"><pre>{escape(chr(10).join(install))}</pre><button type="button" class="copy">{t("Скопировать", "Copy")}</button></div>' if install else ""
    )
    if any(_RUNS_AT_ONCE.search(command) for command in install):
        commands += f'<p class="care">{t("Здесь есть команда, которая скачивает чужой код и сразу его запускает. Сначала посмотри, что в нём.", "One of these commands downloads code and runs it at once. Look at that code first.")}</p>'
    body = (
        f"{_text(r)}{f'<dl>{details}</dl>' if details else ''}{commands}"
        + _links(report, (r.url, t("Открыть на сайте", "Open the site")), (report.notes.get(r.id), t("Описание целиком", "Full description")), (x.get("code_file"), t("Код архивом", "Code archive")), about=r)
    )
    stars = int(x.get("stars") or 0)
    amount = f"{_count(report, stars)} звёзд" if stars >= 1000 else _plural(stars, "звезда", "звезды", "звёзд")
    byline = t(f"{amount} на GitHub", f"{_count(report, stars)} star{'s' * (stars != 1)} on GitHub") if stars else escape(_host(r.url))
    return _item(r, number, _title(report, r), byline, body)


# --- Papers, articles, videos, discussions -----------------------------------------------------------------------------


def _papers(report: Report, items: list[CrawlResult], number: dict[str, int]) -> str:
    t = report.t
    out = []
    for r in items:
        authors = [str(a) for a in r.extra.get("authors") or []]
        who = ", ".join(authors[:3]) + (t(" и ещё ", " and ") + str(len(authors) - 3) + t("", " more") if len(authors) > 3 else "")
        where = ", ".join(str(v) for v in (r.extra.get("venue"), r.extra.get("year")) if v)
        cited = int(r.extra.get("cited") or 0)
        note = t(f"Цитируется: {_count(report, cited)}", f"Cited {_count(report, cited)} times") if cited else ""
        byline = ". ".join(escape(v) for v in (who, where, note) if v)
        entries = [("ГОСТ", citations.gost(r, report.today)), ("APA", citations.apa(r))]
        if not report.ru:
            entries.reverse()
        cite = "".join(
            f'<div class="cite"><b>{name}</b><p>{escape(text)}</p><button type="button" class="copy">{t("Скопировать", "Copy")}</button></div>' for name, text in entries
        )
        body = (
            _text(r)
            + _links(report, (r.extra.get("pdf_file"), t("Открыть PDF", "Open the PDF")), (r.url, t("Страница статьи", "Paper page")), about=r)
            + f'<details><summary>{t("Ссылка для списка литературы", "Reference list entry")}</summary>{cite}</details>'
        )
        out.append(_item(r, number, _title(report, r), byline, body))
    return "".join(out)


def _day(report: Report, value: str) -> str:
    try:
        d = date.fromisoformat(value[:10])
    except ValueError:
        return ""
    return f"{d.day} {_MONTHS_RU[d.month - 1]} {d.year}" if report.ru else f"{_MONTHS_EN[d.month - 1]} {d.day}, {d.year}"


def _articles(report: Report, items: list[CrawlResult], number: dict[str, int]) -> str:
    t = report.t
    out = []
    for r in items:
        text = str(r.extra.get("page_text") or "")
        minutes = max(1, round(len(text) / 1100)) if len(text) > 600 else 0
        byline = ". ".join(
            v for v in (
                escape(_host(r.url)),
                escape(str(r.extra.get("author") or "")),
                _day(report, str(r.extra.get("date") or "")),
                t(f"Читать {_plural(minutes, 'минуту', 'минуты', 'минут')}", f"{minutes} min read") if minutes else "",
            ) if v
        )
        picture = _href(report, r.extra.get("image_file"))
        body = (
            (f'<span class="cover"><img src="{picture}" alt="" loading="lazy"></span>' if picture else "")
            + _text(r)
            + (f'<details><summary>{t("Читать полностью", "Read in full")}</summary><div class="text">{_paragraphs(text)}</div></details>' if minutes else "")
            + _links(report, (r.url, t("Открыть на сайте", "Open the site")), (report.notes.get(r.id), t("Файл с текстом", "Text file")), about=r)
        )
        out.append(_item(r, number, _title(report, r), byline, body, "beside" if picture else ""))
    return "".join(out)


def _paragraphs(markdown: str) -> str:
    """The saved text as plain paragraphs: headings, lists and code keep their shape, everything else is escaped."""
    out: list[str] = []
    for i, part in enumerate(re.split(r"^```[^\n]*$", markdown, flags=re.M)):
        if i % 2:
            out.append(f"<pre>{escape(part.strip())}</pre>")
            continue
        for block in re.split(r"\n\s*\n|\n(?=#{1,6} |[-*] |\d+\. )", part):
            line = re.sub(r"\s+", " ", block).strip()
            if not line or re.fullmatch(r"[|\-: ]+", line):
                continue
            plain = re.sub(r"(\*\*|__|`)(.+?)\1", r"\2", line)
            if heading := re.match(r"#{1,6} (.+)", plain):
                out.append(f"<h4>{escape(heading[1])}</h4>")
            elif bullet := re.match(r"(?:[-*]|\d+\.) (.+)", plain):
                out.append(f'<p class="bullet">{escape(bullet[1])}</p>')
            else:
                out.append(f"<p>{escape(plain)}</p>")
    return "".join(out)


def _videos(report: Report, items: list[CrawlResult], number: dict[str, int]) -> str:
    t = report.t
    out = []
    for r in sorted(items, key=lambda r: not r.extra.get("video_file")):
        saved = _href(report, r.extra.get("video_file"))
        cover = _href(report, r.extra.get("image_file"))
        if saved:
            frame = f'<video controls preload="metadata" src="{saved}"{f""" poster="{cover}" """ if cover else ""}></video>'
        elif cover:
            frame = f'<a class="cover" href="{_href(report, r.url)}"><img src="{cover}" alt="" loading="lazy"></a>'
        else:
            frame = ""
        length = str(r.extra.get("duration") or "")
        byline = ". ".join(
            escape(v) for v in (
                str(r.extra.get("channel") or _host(r.url)),
                length if re.match(r"\d", length) else "",
                t("Сохранено в папке", "Saved in the folder") if saved else "",
            ) if v
        )
        moments = "".join(f"<li>{escape(str(m))}</li>" for m in r.extra.get("timestamps") or [])
        body = (
            frame + _text(r) + (f'<ul class="moments">{moments}</ul>' if moments else "")
            + _links(report, (r.url, t("Открыть на сайте", "Open the site")))
        )
        out.append(_item(r, number, _title(report, r), byline, body, "beside" if cover and not saved else ""))
    return "".join(out)


def _forums(report: Report, items: list[CrawlResult], number: dict[str, int]) -> str:
    return "".join(
        _item(
            r, number, _title(report, r), escape(_host(r.url)),
            _text(r) + _links(report, (r.url, report.t("Открыть обсуждение", "Open the discussion")), about=r),
        )
        for r in items
    )


_RENDER = {"github": _projects, "paper": _papers, "article": _articles, "video": _videos, "forum": _forums}


def _footer(report: Report) -> str:
    t = report.t
    missing = "".join(f"<li>{escape(f['title'])}: {escape(f['reason'])}</li>" for f in report.failures)
    asked = ", ".join(f"«{escape(q)}»" if report.ru else f"“{escape(q)}”" for q in dict.fromkeys(report.expanded.values()))
    return (
        "<footer>"
        + (f"<h2>{t('Что не скачалось', 'What was not downloaded')}</h2><ul>{missing}</ul>" if missing else "")
        + f"<p>{t('Искали так', 'Searched for')}: {asked}. {t('Перевод автоматический, важное сверяй с источником.', 'Translated automatically: check anything important with the source.')}"
        + (" " + t("Часть текстов осталась без перевода: сервис перевода не ответил.", "Some texts were left untranslated: the translation service did not answer.") if _untranslated(report) else "")
        + "</p></footer>"
    )
