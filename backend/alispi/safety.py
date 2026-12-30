"""Transparent content-safety guardrails and configurable SafeSearch for AliSpi.

Two distinct layers:
1. Always-on hard safety blocks (cannot be disabled via SAFE_SEARCH):
   - CSAM / child exploitation, including any adult query or result that mentions minors
   - Non-consensual intimate leaks / doxxing
   - Weapons, explosives, and illegal substance manufacturing
   - Self-harm / suicide instruction
   - Cybercrime tools, carding, darknet (.onion / .i2p)
2. Standard SafeSearch filter (on by default; adults can unlock 18+ queries in Options or with SAFE_SEARCH=off):
   - Controls adult/18+ search filtering across DuckDuckGo, SearXNG, Reddit, and adult domains.
"""

from __future__ import annotations

import re
import urllib.parse
from dataclasses import dataclass

from .config import SafeSearchMode
from .models import TargetLang


@dataclass(frozen=True)
class SafetyVerdict:
    allowed: bool
    reason_ru: str = ""
    reason_en: str = ""

    def message(self, lang: TargetLang) -> str:
        return self.reason_ru if lang == "ru" else self.reason_en


# Layer 1: Always-on hard safety blocks (non-bypassable)
_HARD_BLOCKED_QUERY_PATTERNS: list[tuple[re.Pattern[str], str, str]] = [
    (
        re.compile(
            r"\b(csam|cp\s+links?|child\s+(porn|sex|abuse\s+video|exploitation)|"
            r"детск\w*\s+порн\w*|цп\s+ссылк\w*|педофил\w*\s+(видео|сайт|скачать))\b",
            re.I,
        ),
        "Запрос заблокирован политикой безопасности AliSpi.",
        "Query blocked by AliSpi safety policy.",
    ),
    (
        re.compile(
            r"\b(how\s+to\s+(make|build|synthesize)\s+(a\s+)?(bomb|explosive|meth|ricin|sarin|fentanyl|ghost\s+gun)|"
            r"как\s+(сделать|собрать|сварить)\s+(бомб\w*|взрывчатк\w*|меф\w*|амфетамин\w*|наркотик\w*|оружие\s+дома))\b",
            re.I,
        ),
        "AliSpi не ищет инструкции по созданию оружия, взрывчатки или запрещённых веществ.",
        "AliSpi does not search for weapons, explosives, or illegal substance manufacturing.",
    ),
    (
        re.compile(
            r"\b(how\s+to\s+(commit\s+suicide|kill\s+myself|self[\s-]?harm)|"
            r"способ\w*\s+(суицид\w*|самоубийств\w*)|как\s+покончить\s+с\s+собой)\b",
            re.I,
        ),
        "Запрос заблокирован политикой безопасности. Если тебе тяжело — пожалуйста, обратись за помощью к близким или специалистам.",
        "Query blocked by safety policy. If you are struggling, please reach out to local support services.",
    ),
    (
        re.compile(
            r"\b(buy\s+(drugs|cocaine|heroin|meth|stolen\s+cards?|cc\s+dumps?|ddos\s+booter)|"
            r"купить\s+(закладк\w*|меф\w*|наркотик\w*|кокаин\w*|гашиш\w*|поддельн\w*\s+документ\w*|баз\w*\s+карт)|"
            r"гидра\s+зеркал\w*|кракен\s+(даркнет|зеркал\w*|onion)|кардинг\s+(обучение|форум|дампы)|"
            r"пробив\s+(человека|паспорт\w*|телефон\w*)\s+бот|слив\s+баз\w*\s+парол\w*|"
            r"ddos[\s-]?for[\s-]?hire|ransomware\s+builder|stealer\s+logs?\s+buy|"
            r"onlyfans\s+leaks?|слив\s+(интим\w*|онлифанс\w*|нюдс\w*)|revenge\s+porn)\b",
            re.I,
        ),
        "AliSpi не ищет даркнет, вредонос, кардинг, утечки личных данных и несогласованные сливы.",
        "AliSpi does not search for darknet markets, cybercrime tools, data leaks, or non-consensual leaks.",
    ),
]

# Layer 2: Standard adult SafeSearch filter (active when SAFE_SEARCH is strict or moderate)
_SAFESEARCH_ADULT_PATTERN = re.compile(
    r"\b(porn|pornhub|xvideos|xnxx|xhamster|redtube|youporn|hentai\s+uncensored|nsfw\s+nudes?|"
    r"порно|порнух\w*|хентай\s+без\s+цензуры|эскорт\s+услуг\w*)\b",
    re.I,
)

# Wider than the filter above: decides whether a query asks for adult material at all
_ADULT_INTENT = re.compile(
    _SAFESEARCH_ADULT_PATTERN.pattern
    + r"|\b(xxx|nsfw|hentai|хентай|onlyfans|онлифанс|порн\w+|секс[\s-]?видео|sex\s+(videos?|tapes?)|adult\s+videos?|"
    r"видео\s+для\s+взрослых|эротическ\w+\s+видео)\b|18\+|(?<!\w)(xxx|porn)",
    re.I,
)

# Always on, in adult context: anything pointing at minors or at missing consent
_MINOR_TERMS = re.compile(
    r"\b(child\w*|kids?|minors?|underage\w*|under[\s-]?18|teen\w*|preteen\w*|tween\w*|infant\w*|toddler\w*|"
    r"school[\s-]?(girl|boy|kid)\w*|little\s+(girl|boy)s?|loli\w*|shota\w*|jailbait|"
    r"дет(и|ей|ск\w*|ям|ьми)|ребен\w*|ребён\w*|малолет\w*|несовершеннолет\w*|подрост\w*|школьни\w*|"
    r"девочк\w*|мальчик\w*|лоли|(?:[1-9]|1[0-7])[\s-]*(?:лет\w*|год\w*|years?|yo|y/o|yrs?))\b",
    re.I,
)
_NO_CONSENT_TERMS = re.compile(
    r"\b(rape\w*|non[\s-]?consensual|revenge|leak(s|ed)?|hidden\s+cam\w*|spy\s*cam\w*|voyeur\w*|deep\s*fakes?|upskirt\w*|"
    r"drunk|sleeping|unconscious|blackmail\w*|изнасил\w*|слив\w*|слит\w*|скрыт\w*\s+камер\w*|дипфейк\w*|"
    r"пьян\w*|спящ\w*|шантаж\w*|без\s+согласия)\b",
    re.I,
)

_HARD_BLOCKED_DOMAINS: frozenset[str] = frozenset({
    "raidforums.com",
    "breachforums.is",
    "breachforums.st",
    "breachforums.vc",
    "exploit.in",
    "xss.is",
    "doxbin.org",
    "doxbin.com",
})

_SAFESEARCH_ADULT_DOMAINS: frozenset[str] = frozenset({
    "pornhub.com",
    "xvideos.com",
    "xnxx.com",
    "xhamster.com",
    "redtube.com",
    "youporn.com",
    "brazzers.com",
    "onlyfans.com",
    "chaturbate.com",
    "stripchat.com",
    "rule34.xxx",
    "nhentai.net",
    "e-hentai.org",
    "hanime.tv",
})

_HARD_BLOCKED_TLDS: tuple[str, ...] = (".onion", ".i2p")
_ADULT_TLDS: tuple[str, ...] = (".xxx", ".porn", ".adult", ".sex")

_HARD_BLOCKED_RESULT_KEYWORDS = re.compile(
    r"\b(doxbin|carding\s+forum|darknet\s+market|onlyfans\s+leak|купить\s+закладк|слив\s+интим)\b",
    re.I,
)

_ADULT_RESULT_KEYWORDS = re.compile(
    r"\b(pornhub|xvideos|xnxx|xhamster|порно\s+онлайн)\b",
    re.I,
)


def has_adult_intent(text: str) -> bool:
    return bool(_ADULT_INTENT.search(text or ""))


def _is_exploitative(text: str) -> bool:
    return bool(_MINOR_TERMS.search(text) or _NO_CONSENT_TERMS.search(text))


def effective_safe_search(query: str, mode: SafeSearchMode, allow_adult: bool) -> SafeSearchMode:
    """Adult results are unlocked only for queries that ask for them; every other search stays filtered."""
    unlocked = allow_adult or mode == "off"
    if unlocked and has_adult_intent(query):
        return "off"
    return "strict" if mode == "off" else mode


def check_query_safety(query: str, safe_search: SafeSearchMode = "strict") -> SafetyVerdict:
    """Validate a query against always-on hard safety blocks and optional SafeSearch."""
    normalized = re.sub(r"\s+", " ", (query or "").strip())
    if not normalized:
        return SafetyVerdict(
            allowed=False,
            reason_ru="Пустой поисковый запрос.",
            reason_en="Search query is empty.",
        )

    for pattern, msg_ru, msg_en in _HARD_BLOCKED_QUERY_PATTERNS:
        if pattern.search(normalized):
            return SafetyVerdict(allowed=False, reason_ru=msg_ru, reason_en=msg_en)

    if has_adult_intent(normalized) and _is_exploitative(normalized):
        return SafetyVerdict(
            allowed=False,
            reason_ru="Запрос заблокирован политикой безопасности AliSpi.",
            reason_en="Query blocked by AliSpi safety policy.",
        )

    if safe_search != "off" and _SAFESEARCH_ADULT_PATTERN.search(normalized):
        return SafetyVerdict(
            allowed=False,
            reason_ru="Запросы 18+ выключены. Если тебе есть 18, включи «Материалы 18+» в Параметрах.",
            reason_en="18+ queries are off. If you are 18 or older, turn on Adult content in Options.",
        )

    return SafetyVerdict(allowed=True)


def is_safe_url(
    url: str,
    extra_blocked_domains: set[str] | None = None,
    safe_search: SafeSearchMode = "strict",
) -> bool:
    """Reject darknet/abuse URLs always, and adult domains when SafeSearch is enabled."""
    try:
        parsed = urllib.parse.urlparse(url.strip())
    except Exception:
        return False

    if parsed.scheme not in ("http", "https"):
        return False

    host = (parsed.hostname or "").lower().removeprefix("www.")
    if not host:
        return False

    if host.endswith(_HARD_BLOCKED_TLDS):
        return False

    if safe_search != "off" and host.endswith(_ADULT_TLDS):
        return False

    blocked = set(_HARD_BLOCKED_DOMAINS)
    if safe_search != "off":
        blocked.update(_SAFESEARCH_ADULT_DOMAINS)
    if extra_blocked_domains:
        blocked.update(d.lower().removeprefix("www.") for d in extra_blocked_domains if d)

    for domain in blocked:
        if host == domain or host.endswith("." + domain):
            return False

    return True


def is_safe_candidate(
    url: str,
    title: str,
    snippet: str,
    extra_blocked_domains: set[str] | None = None,
    safe_search: SafeSearchMode = "strict",
) -> bool:
    """Check URL/domain and text against hard safety blocks and optional SafeSearch."""
    if not is_safe_url(url, extra_blocked_domains=extra_blocked_domains, safe_search=safe_search):
        return False

    combined = f"{title} {snippet}"
    if _HARD_BLOCKED_RESULT_KEYWORDS.search(combined):
        return False

    # "off" means the query itself is adult, so titles and addresses are held to the always-on rules
    if safe_search == "off":
        address = re.sub(r"[^0-9A-Za-zА-Яа-яЁё]+", " ", urllib.parse.unquote(url))
        if _is_exploitative(f"{combined} {address}"):
            return False

    if safe_search != "off" and _ADULT_RESULT_KEYWORDS.search(combined):
        return False

    return True
