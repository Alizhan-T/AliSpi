"""Keeps results on topic: which languages to search, and how well a result matches the query."""

from __future__ import annotations

import re

from .models import RawCandidate

AUTO_LANGUAGE = "AUTO"

_FILLER = frozenset({
    "the", "and", "for", "with", "how", "what", "about", "from", "best", "near", "are",
    "как", "для", "или", "что", "это", "при", "про", "под", "без", "все", "где", "мне", "найди", "найти", "покажи", "самые",
    "видео", "video", "videos", "ролик", "ролики",
    "статья", "статьи", "статей", "статью", "article", "articles", "papers", "реферат", "реферата", "курсовая", "курсовую",
    "курсовой", "диплом", "дипломная", "доклад", "эссе", "essay", "coursework",
})
_CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]")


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


def score(cand: RawCandidate, queries: dict[str, str]) -> float:
    """Best match against any language version of the query; words in the title count more."""
    return max(
        (0.6 * coverage(q, cand.title) + 0.4 * coverage(q, f"{cand.title} {cand.snippet}") for q in queries.values()),
        default=1.0,
    )


def is_relevant(cand: RawCandidate, queries: dict[str, str], allowed_langs: set[str]) -> bool:
    lang = detect_lang(cand.title)
    if lang != "EN" and lang not in allowed_langs:
        return False
    text = f"{cand.title} {cand.snippet}"
    for query in queries.values():
        needed = 0.5 if len(query_stems(query)) <= 2 else 0.34
        if coverage(query, text) >= needed:
            return True
    return False
