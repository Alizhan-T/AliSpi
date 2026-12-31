"""The map of a search: what the found pages talk about, which pages say it, and what is already clear."""

from __future__ import annotations

import re
import urllib.parse
from collections import Counter, defaultdict
from collections.abc import Callable
from dataclasses import dataclass, field
from functools import lru_cache

from .models import CrawlResult, RawCandidate
from .relevance import _FILLER, _stem, detect_lang, forms

MAX_TOPICS = 7
_WORD = re.compile(r"[^\W\d_][^\W_]*(?:-[^\W_]+)*")
# Headings every page has; they name a part of the page and not a subject
_EMPTY_HEADING = re.compile(
    r"^(?:введени|заключени|вывод|содержани|оглавлени|источник|литератур|список|ссылк|примечани|см\. также|смотрите|читайте|похожи|комментари|вопрос|ответ|автор|об авторе|итог|главное|кратк|часть|глава|"
    r"\d+$|introduction|conclusion|contents|references|further|see also|related|comments?|faq|frequently|about|summary|overview|key |notes|sources|author|share|what is |table of|abstract|background|results|discussion|methods?|bibliograph|external)",
    re.I,
)
_LINK_WORDS = frozenset(
    "и в во на с со к ко о об от до из за по у не но а или для при как что это его её их the a an of in on to for and or is are by with from as at its it be this that how what why when where which who do does did can could will would you your we our i my they so if not no than then there has have had up out more most как что где когда почему зачем ли же бы чем такое".split()
)
_WEAK = frozenset(
    "также можно который которые которая которое которых быть были было была будет может могут более менее только если когда чтобы после между через очень другие других каждый каждая является являются "
    "время года году лет часть части пример примеры примера случае помощью результате образом данный данная данные такой такая такие этого этой этих этом всех всего одной одного одна один первый первая второй вторая "
    "основные основная основной различные различных большое большой новые новый самый просто именно процесс процесса процессе процессы нужно важно например поэтому однако "
    "which their there these those where while would could should other than then them they have been were also more most some such into over only your does when between during about after before being first using used "
    "many make made different important example process called known through because each both very just like even well there part parts time year years people work works need needs take takes help helps new one two three click read free best good great learn more website page pages site articles article right left side next previous object objects github stars badge license readme install installation version features feature support docs access https file files share links link ingredients documentation place start end hours hour minutes want look looks full little lot thing things kind type types number form forms level объект объекты объекта объектов способ способы вид виды вещество вещества количество условия условие образование вид вопрос вопросы ответ человек люди день дни час часы минута минуты раз страница сайт статья рисунок таблица фото видео рецепт рецепты автор тема роль значение основа ряд группа форма приготовление ингредиент ингредиенты общий главный следующий отдельный собственный хороший лучший".split()
)


@dataclass
class Topic:
    name: str  # in the reader's language
    ids: list[str]
    sites: int
    key: tuple[str, ...] = ()  # beginnings of its words, the same for every form of the name
    says: str = ""  # one sentence about it from a page
    source: str = ""  # the id of that page

    @property
    def id(self) -> str:
        return " ".join(self.key)


@dataclass
class _Phrase:
    names: Counter[str] = field(default_factory=Counter)
    pages: dict[str, float] = field(default_factory=dict)


def page_of(r: CrawlResult | RawCandidate) -> str:
    title = r.original_title if isinstance(r, CrawlResult) else r.title
    text = r.original_snippet if isinstance(r, CrawlResult) else r.snippet
    body = str(r.extra.get("page_text") or "") or _readable(str(r.extra.get("readme") or "")) or text
    return f"# {title}\n\n{body}"


def _readable(readme: str) -> str:
    """A project description without code, badges, tables and addresses."""
    text = re.sub(r"```.*?```|<!--.*?-->|<[^>]+>", " ", readme, flags=re.S)
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", text)
    return re.sub(r"https?://\S+|^\|.*$|`[^`]*`", " ", text, flags=re.M)


def _site(url: str) -> str:
    return (urllib.parse.urlparse(url).hostname or "").removeprefix("www.")


def _key(phrase: str) -> tuple[str, ...]:
    return tuple(_stem(w.lower()) for w in _WORD.findall(phrase) if w.lower() not in _LINK_WORDS)


@lru_cache(maxsize=30_000)
def _form(word: str):  # noqa: ANN202
    return forms().parse(word)[0]


@lru_cache(maxsize=30_000)
def _part(word: str) -> str:
    """noun, adjective or nothing of use for a name."""
    if not re.search(r"[а-яё]", word, re.I):
        if len(word) < 4 or re.search(r"(?:ly|ed)$", word.lower()):
            return ""
        return "adjective" if re.search(r"(?:ous|ful|ive|able|ible|ical|etic|less|ary)$", word.lower()) else "noun"
    form = _form(word.lower())
    if "NOUN" in form.tag and "Abbr" not in form.tag:
        return "noun"
    return "adjective" if {"ADJF"} in form.tag and not {"Apro"} in form.tag else ""


def _russian_name(words: list[str]) -> str:
    """The dictionary form of a name: "углекислого газа" -> "углекислый газ", "цикла Кальвина" -> "цикл Кальвина"."""
    if len(words) == 1:
        form = _form(words[0].lower())
        plural = {"plur"} in form.tag and form.score > 0.5
        said = form.inflect({"nomn", "plur"} if plural else {"nomn"})
        return said.word if said else words[0].lower()
    if _part(words[0]) == "adjective":
        noun = _form(words[1].lower())
        plural = {"plur"} in noun.tag
        shape = {"nomn", "plur"} if plural else {"nomn", "sing"} | ({noun.tag.gender} if noun.tag.gender else set())
        adjective, head = _form(words[0].lower()).inflect(shape), noun.inflect({"nomn", "plur" if plural else "sing"})
        if not adjective or not head:
            return ""
        return f"{adjective.word} {head.word.capitalize() if words[1][0].isupper() else head.word}"
    head = _form(words[0].lower())
    said = head.inflect({"nomn"})
    rest = words[1] if words[1][0].isupper() else words[1].lower()
    return f"{said.word} {rest}" if said else ""


def _fits_together(a: str, b: str) -> bool:
    """A quality with its thing, or a thing with what it belongs to."""
    if _part(b) != "noun" or not _part(a):
        return False
    if not re.search(r"[а-яё]", a + b, re.I):
        return True
    if not (re.search(r"[а-яё]", a, re.I) and re.search(r"[а-яё]", b, re.I)):
        return False
    if _part(a) == "noun":
        return any({"NOUN", "gent"} in p.tag for p in forms().parse(b.lower())[:3])
    return True


def _phrases(text: str) -> list[tuple[str, float]]:
    """Names for topics found in one text: its short headings, telling nouns, and words that belong together."""
    found: list[tuple[str, float]] = []
    for line in text[:14_000].splitlines():
        heading = re.match(r"#{1,4} +(.+)", line)
        if heading:
            name = re.sub(r"[*_`]|\[\d+\]|^\s*(?:шаг|этап|step)?\s*(?:\d+|[IVX]+)[.):]\s*", "", heading[1], flags=re.I).strip(" .:—–-?!«»\"")
            name = re.split(r"\s[—–|-]\s|: |\(|\?", name)[0].strip()
            words = _WORD.findall(name)
            meaning = [w for w in words if w.lower() not in _LINK_WORDS] if words and words[0].lower() not in _LINK_WORDS else []
            if (
                1 <= len(meaning) <= 3 and 4 <= len(name) <= 36 and not _EMPTY_HEADING.search(name) and not re.search(r"\d", name)
                and all(_part(w) for w in meaning) and _part(meaning[-1]) == "noun" and meaning[0].lower() not in _WEAK
            ):
                found.append((name, 3.0))
            line = heading[1]
        for sentence in re.split(r"[.!?;:,()«»\"\n|*`]", line):
            words = _WORD.findall(sentence)
            for i, a in enumerate(words):
                if len(a) < 4 or a.lower() in _WEAK or a.lower() in _FILLER or a.lower() in _LINK_WORDS:
                    continue
                russian = bool(re.search(r"[а-яё]", a, re.I))
                if _part(a) == "noun" and len(a) >= 5 and (russian or not re.search(r"(?:ing|al|er|es|en)$", a.lower())):
                    name = _russian_name([a]) if russian else a.lower()
                    if name not in _WEAK:
                        found.append((name, 0.6))
                b = words[i + 1] if i + 1 < len(words) else ""
                if len(b) < 4 or b.lower() in _WEAK or b.lower() in _FILLER or not _fits_together(a, b):
                    continue
                if name := _russian_name([a, b]) if russian else f"{a} {b}" if b[0].isupper() and a[0].isupper() else f"{a} {b}".lower():
                    found.append((name, 1.4))
                c = words[i + 2] if i + 2 < len(words) else ""
                if not russian and len(c) >= 4 and c.lower() not in _WEAK and _part(c) == "noun":
                    found.append((f"{a} {b} {c}".lower(), 1.4))
    return found


def topics(results: list[CrawlResult], queries: list[str], lang: str, earlier: list[str] | None = None) -> list[Topic]:
    """The subjects most of the sites speak of, in the words the pages themselves use.

    `earlier` holds the ids shown a moment ago: they are kept while they still hold, so the map grows instead of jumping.
    """
    asked = {s for q in queries for s in _key(q)}

    def _is_asked(stem: str) -> bool:
        return any(stem.startswith(s) or (s.startswith(stem) and len(stem) > 3) for s in asked)

    phrases: dict[tuple[str, ...], _Phrase] = defaultdict(_Phrase)
    texts = {r.id: page_of(r) for r in results}
    sites = {r.id: _site(r.url) for r in results}
    for r in results:
        counts: Counter[tuple[str, ...]] = Counter()
        for name, weight in _phrases(texts[r.id]):
            key = _key(name)
            if not key or all(_is_asked(k) for k in key):
                continue  # says no more than the query itself
            counts[key] += weight
            phrases[key].names[name] += weight
        for key, n in counts.items():
            phrases[key].pages[r.id] = n

    def _strength(phrase: _Phrase) -> float:
        return sum(min(n, 8) for n in phrase.pages.values())

    scored: list[tuple[float, tuple[str, ...], _Phrase]] = []
    for key, phrase in phrases.items():
        n_sites, strength = len({sites[i] for i in phrase.pages}), _strength(phrase)
        if strength < 3 or n_sites < 2:
            continue
        if any(len(longer) > len(key) and _strength(phrases[longer]) >= 0.6 * strength for longer in _longer(key, phrases)):
            continue  # always a part of a longer name: "supermassive black" of "supermassive black hole"
        kept = 1.4 if earlier and " ".join(key) in earlier else 1.0
        scored.append((kept * n_sites * (1 + strength / 6) * (2.2 if len(key) > 1 else 1.0), key, phrase))
    scored.sort(key=lambda item: -item[0])

    chosen: list[Topic] = []
    used: list[set[str]] = []
    for _, key, phrase in scored:
        own = {k for k in key if not _is_asked(k)}
        if any(a.startswith(b) or b.startswith(a) for taken in used for a in own for b in taken):
            continue
        ids = _mentions(key, texts, _is_asked)
        if not ids:
            continue
        used.append(own)
        name = max(phrase.names, key=lambda n: (phrase.names[n], -len(n)))
        chosen.append(Topic(name[:1].upper() + name[1:], ids, len({sites[i] for i in ids}), key))
        if len(chosen) == MAX_TOPICS:
            break
    return chosen


def _longer(key: tuple[str, ...], phrases: dict[tuple[str, ...], _Phrase]) -> list[tuple[str, ...]]:
    return [k for k in phrases if len(k) == len(key) + 1 and (k[: len(key)] == key or k[1:] == key)] if len(key) == 2 else []


def _mentions(key: tuple[str, ...], texts: dict[str, str], is_asked: Callable[[str], bool]) -> list[str]:
    """Pages that speak of the topic: all its own words stand close to each other at least once."""
    own = [k for k in key if not is_asked(k)] or list(key)
    first, rest = own[0], own[1:]
    found: list[tuple[int, str]] = []
    for id_, text in texts.items():
        low = text.lower()
        n = 0
        for m in re.finditer(rf"\b{re.escape(first)}", low):
            around = low[max(0, m.start() - 60) : m.end() + 60]
            n += all(re.search(rf"\b{re.escape(k)}", around) for k in rest)
        if n:
            found.append((n, id_))
    return [id_ for _, id_ in sorted(found, key=lambda pair: -pair[0])]


def pages_about(name: str, results: list[CrawlResult], queries: list[str]) -> list[str]:
    asked = {s for q in queries for s in _key(q)}
    key = _key(name)
    return _mentions(key, {r.id: page_of(r) for r in results}, lambda stem: stem in asked) if key else []


def explain(topic: Topic, results: list[CrawlResult], queries: list[str], lang: str, taken: set[str]) -> None:
    """Finds a sentence that tells something about the topic by itself, in the reader's language."""
    from .report import telling_sentences

    key = _key(topic.name)
    by_id = {r.id: r for r in results}
    best = 0.0
    for id_ in topic.ids[:8]:
        for value, sentence in telling_sentences(by_id[id_], [*queries, topic.name], lang, 14_000) if id_ in by_id else ():
            low = sentence.lower()
            places = [m.start() for k in key[:1] for m in re.finditer(rf"\b{re.escape(k)}", low)]
            if sentence in taken or not places or not all(re.search(rf"\b{re.escape(k)}", low) for k in key):
                continue
            value += 0.5 * (places[0] < 40)  # the sentence is about it, not only mentions it
            if value > best:
                best, topic.says, topic.source = value, sentence, id_
    if topic.says:
        taken.add(topic.says)


def split_by_language(results: list[CrawlResult]) -> dict[str, list[CrawlResult]]:
    groups: dict[str, list[CrawlResult]] = defaultdict(list)
    for r in results:
        groups[detect_lang(page_of(r)[:600])].append(r)
    return groups
