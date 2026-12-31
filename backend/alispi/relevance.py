"""Keeps results on topic: which languages to search, and how well a result matches the query."""

from __future__ import annotations

import re
from collections.abc import Iterable
from functools import lru_cache

from .models import RawCandidate
from .safety import has_adult_intent

AUTO_LANGUAGE = "AUTO"

SHORTS = "Shorts"  # shown instead of a duration when only the format is known
CLIP_PENALTY = 0.3
_WANTS_CLIPS = re.compile(r"\bshorts\b|\bshort (?:video|clip)|\breels?\b|tik.?tok|шортс|коротк|рилс|тик.?ток", re.I)

_FILLER = frozenset({
    "the", "and", "for", "with", "how", "what", "about", "from", "best", "near", "are",
    "как", "для", "или", "что", "это", "при", "про", "под", "без", "все", "где", "мне", "найди", "найти", "покажи", "самые",
    "видео", "video", "videos", "ролик", "ролики", "кратко", "коротко", "подробно", "briefly",
    "статья", "статьи", "статей", "статью", "article", "articles", "papers", "реферат", "реферата", "курсовая", "курсовую",
    "курсовой", "диплом", "дипломная", "доклад", "эссе", "essay", "coursework",
})
_CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]")


_GLUED = re.compile(r"(?<=[a-zа-яё0-9.!?…)])(?=[A-ZА-ЯЁ][a-zа-яё]+ )|(?<=[a-zа-яё.!?…)])(?=[A-ZА-ЯЁ]{4,} )")
_AFTER_SITE = re.compile(r"(\s[-–—|] (?:video )?Dailymotion)(?=[A-ZА-ЯЁ]).*$")  # a seam even in a short title
_CAMEL_NAMES = re.compile(r"(?:You|Tik|Git|Linked|Java|Open|Chat|Face|Whats|Stack|Power|Mac|Pay)$")


def tidy_title(title: str) -> str:
    """The metasearch sometimes glues several titles of one page together: keep the first and a sensible length."""
    title = re.sub(r"[\s\u00ad\u115f\u1160\u200b-\u200f\u2060-\u2064\u2800\u3164\ufeff\uffa0]+", " ", title).strip()  # sites use invisible letters to stand out
    title = re.sub(r"\s+[-–—|]\s+(?:смотреть (?:видео )?онлайн|смотреть видео)\b.*$", "", title, flags=re.I)
    title = _AFTER_SITE.sub(r"\1", title)
    if len(title) > 90:
        for seam in _GLUED.finditer(title):
            if seam.start() >= 15 and not _CAMEL_NAMES.search(title[: seam.start()]):
                title = title[: seam.start()]
                break
    return title if len(title) <= 140 else title[:139].rsplit(" ", 1)[0] + "…"


def in_language(text: str, lang: str) -> bool:
    """Whether a text can be shown to a Russian or English reader as it is."""
    letters = re.findall(r"[^\W\d_]", text)
    if not letters or re.search(r"[ўқғҳәңөұүһіїєґ]", text, re.I):
        return False
    cyrillic = sum("а" <= c.lower() <= "я" or c in "ёЁ" for c in letters)
    return cyrillic > len(letters) * 0.6 if lang.lower() == "ru" else all(c.isascii() for c in letters) and detect_lang(text) == "EN"


def detect_lang(text: str) -> str:
    if re.search(r"[\u3040-\u30ff]", text):
        return "JA"
    if re.search(r"[\uac00-\ud7af]", text):
        return "KO"
    if re.search(r"[\u4e00-\u9fff]", text):
        return "ZH"
    if re.search(r"[а-яА-ЯёЁ]", text):
        return "RU"
    return "EN"


def resolve_languages(query: str, languages: list[str]) -> list[str]:
    """AUTO means the language of the query plus English. The query's own language always comes first."""
    own = detect_lang(query)
    wanted = [lang.upper() for lang in languages]
    if not wanted or AUTO_LANGUAGE in wanted:
        wanted = [own, "EN"]
    ordered = [own] if own in wanted else []
    return list(dict.fromkeys(ordered + wanted))


def _stem(word: str) -> str:
    if len(word) <= 3:
        return word
    if detect_lang(word) != "RU":
        return word[: max(3, len(word) - 2)]
    diminutive = re.sub(r"(ик|ек|ок)(и|ов|а|у|е|ам|ами|ах|ом)?$", "", word)
    return diminutive if 3 <= len(diminutive) < len(word) else word[: max(3 if len(word) < 6 else 4, len(word) - 3)]


def subject(query: str) -> str:
    """The query without service words: "articles about photosynthesis" -> "photosynthesis"."""
    kept = [w for w in query.split() if re.sub(r"[^\w]", "", w).lower() not in _FILLER]
    return " ".join(kept) or query


def query_stems(query: str) -> list[str]:
    """Meaningful query words, shortened so that other word forms still match (котики -> кот)."""
    words = [w for w in re.findall(r"[^\W_]+", query.lower()) if len(w) >= 3 or w.isdigit()]
    words = [w for w in words if w not in _FILLER] or words
    return list(dict.fromkeys(_stem(w) for w in words))


def coverage(query: str, text: str) -> float:
    """Share of the query's meaningful words found in the text, from 0 to 1."""
    if _CJK.search(query):  # no spaces between words: compare character pairs
        compact = re.sub(r"\s+", "", query)
        pairs = {compact[i : i + 2] for i in range(len(compact) - 1)} or {compact}
        return sum(p in text for p in pairs) / len(pairs)
    stems = query_stems(query)
    if not stems:
        return 1.0
    words = re.findall(r"[^\W_]+", text.lower())
    return sum(any(w.startswith(s) for w in words) for s in stems) / len(stems)


def is_short_clip(cand: RawCandidate) -> bool:
    """Shorts and videos under a minute. A video of unknown length is not a clip."""
    if cand.type != "video":
        return False
    length = str(cand.extra.get("duration") or "")
    if length == SHORTS or "/shorts/" in cand.url:
        return True
    if not re.fullmatch(r"\d+(?::\d{1,2}){1,2}", length):
        return False
    seconds = 0
    for part in length.split(":"):
        seconds = seconds * 60 + int(part)
    return 0 < seconds < 60


def clip_penalty(cand: RawCandidate, queries: Iterable[str]) -> float:
    """Full videos go before short clips, unless the user asks for clips. A much better match still wins."""
    return CLIP_PENALTY if is_short_clip(cand) and not any(_WANTS_CLIPS.search(q) for q in queries) else 0.0


def score(cand: RawCandidate, queries: dict[str, str]) -> float:
    """Best match against any language version of the query; words in the title count more."""
    match = max(
        (0.6 * coverage(q, cand.title) + 0.4 * coverage(q, f"{cand.title} {cand.snippet}") for q in queries.values()),
        default=1.0,
    )
    return match - clip_penalty(cand, queries.values())


# What people do with a subject or how they praise it: "how to cook pilaf" is about pilaf
_GENERAL = frozenset(
    "cook cooking make making build building create creating learn start starting use using get getting buy find watch play choose work works working form forms formed forming become grow fix solve write "
    "release date price time download depth detail details best top funny cute easy simple quick good great cool popular free online full complete ultimate detailed latest new old open source public modern beginner beginners dummies kids students guide guides tutorial "
    "tutorials walkthrough lesson lessons course courses recipe recipes tips tricks ideas list examples example review reviews compilation moments explained explanation overview introduction intro basics step steps "
    "scientific abstract essay report thesis coursework presentation research study studies paper papers news facts summary brief briefly short project projects repository repo github code tool tools library app apps "
    "смешной смешное веселый веселое прикольный прикольное милый лучший лучшее хороший простой простое легкий быстрый быстрое домашний полный подробный новый новое бесплатный современный научный научное популярный "
    "рецепт гайд урок уроки курс курсы советы совет список пример обзор подборка прикол объяснение введение основа основы шаг начинающий новичок ребенок научный исследование новость факт кратко краткий коротко "
    "проект код программа инструмент библиотека приложение способ инструкция реферат доклад эссе презентация конспект условие значение причина дата выход подробно".split()
)
# Different words for one thing in everyday searches
_SAME = (
    frozenset("кот котик кошка кошечка котенок".split()), frozenset("собака собачка пес щенок".split()), frozenset("машина автомобиль авто тачка".split()),
    frozenset("фильм кино".split()), frozenset("телефон смартфон".split()), frozenset("крипта криптовалюта биткоин".split()), frozenset("ии нейросеть интеллект".split()),
)
_PLACE_WORDS = frozenset("in for of about with on to from by at and or vs versus without into".split())
_ENDINGS = r"(?:s|es|\u2019s|'s)?"


@lru_cache(maxsize=1)
def forms():  # noqa: ANN202
    """The dictionary of Russian word forms, opened on first use."""
    import pymorphy3

    return pymorphy3.MorphAnalyzer(lang="ru")


@lru_cache(maxsize=30_000)
def lemma(word: str) -> tuple[str, str]:
    """The dictionary form of a Russian word and its part of speech."""
    form = forms().parse(word)[0]
    return form.normal_form.replace("ё", "е"), str(form.tag.POS or "")


@lru_cache(maxsize=500)
def essentials(query: str) -> tuple[str, ...]:
    """The words a page has to have: nouns in Russian, the last word of every phrase in English.

    "machine learning in medicine" -> learning, medicine; "смешные котики" -> котик.
    """
    words = re.findall(r"[^\W_]+(?:-[^\W_]+)*", query.lower().replace("ё", "е"))
    if detect_lang(query) == "RU":
        kinds: dict[str, list[str]] = {"name": [], "quality": []}
        for w in words:
            base, part = lemma(w)
            if len(w) < 3 or w.isdigit() or {w, base} & (_FILLER | _GENERAL):
                continue
            if w.isascii() or not forms().word_is_known(w):  # a name: iphone, гта
                kinds["name"].append(w)
            elif part in ("NOUN", "ADJF"):
                kinds["name" if part == "NOUN" else "quality"].append(base)
        return tuple(dict.fromkeys(kinds["name"] or kinds["quality"]))  # "выучить английский" has no noun
    if detect_lang(query) != "EN":
        return ()
    found, phrase = [], []
    for w in [*words, "of"]:
        if w not in _PLACE_WORDS:
            phrase.append(w)
            continue
        telling = [p for p in phrase if len(p) >= 3 and not p.isdigit() and p not in _GENERAL and p not in _FILLER and not p.endswith("ly")]
        found += telling[-1:]
        phrase = []
    return tuple(dict.fromkeys(found))


@lru_cache(maxsize=500)
def _pattern(word: str) -> re.Pattern[str]:
    base = re.sub(r"(?<=[^s])s$", "", word) if len(word) > 3 else word
    if len(base) > 5:
        return re.compile(rf"\b{re.escape(base[: max(5, len(base) - 2)])}", re.I)
    return re.compile(rf"\b{re.escape(base)}{_ENDINGS}\b", re.I)  # "cat" is not "category"


def names_subject(query: str, text: str) -> float:
    """The share of the query's essential words the text has, from 0 to 1. Without such words nothing is demanded."""
    needed = essentials(query)
    if not needed or has_adult_intent(query):  # adult sites name their pages by anything but the subject
        return 1.0
    low = text.lower().replace("ё", "е")
    lemmas: set[str] = set()
    if any(not w.isascii() for w in needed):
        said = set(re.findall(r"[а-я]{3,}", low))
        lemmas = said | {lemma(w)[0] for w in said}

    def _has(word: str) -> bool:
        if word.isascii():
            return bool(_pattern(word).search(low))
        root = re.sub(r"(?:ик|ек|ок)$", "", word)  # котик -> кот, котята
        if word in lemmas or root in lemmas or any(word in same and same & lemmas for same in _SAME):
            return True
        if len(word) >= 5:
            return any(other.startswith(word[: max(5, len(word) - 2)]) for other in lemmas)
        return root != word and any(re.fullmatch(rf"{root}(?:ик|ят|ен|енок|яра)\w*", other) for other in lemmas)

    return sum(_has(w) for w in needed) / len(needed)


def on_topic(cand: RawCandidate, queries: Iterable[str]) -> float:
    return max((names_subject(q, f"{cand.title} {cand.snippet}") for q in queries), default=1.0)


def is_named(cand: RawCandidate, queries: Iterable[str]) -> bool:
    """Whether the title itself says what the video is about. Descriptions are full of other names, so the rest are only spare ones."""
    return any(names_subject(q, cand.title) >= 0.5 for q in queries)


def is_relevant(cand: RawCandidate, queries: dict[str, str], allowed_langs: set[str]) -> bool:
    lang = detect_lang(cand.title)
    if lang != "EN" and lang not in allowed_langs:
        return False
    text = f"{cand.title} {cand.snippet}"
    for query in queries.values():
        needed = 0.5 if len(query_stems(query)) <= 2 else 0.34
        if coverage(query, text) >= needed and names_subject(query, text) >= 0.5:
            return True
    return False
