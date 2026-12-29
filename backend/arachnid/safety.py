"""Transparent content-safety guardrails and configurable SafeSearch for Arachnid.

Two distinct layers:
1. Always-on hard safety blocks (cannot be disabled via SAFE_SEARCH):
   - CSAM / child exploitation
   - Non-consensual intimate leaks / doxxing
   - Weapons, explosives, and illegal substance manufacturing
   - Self-harm / suicide instruction
   - Cybercrime tools, carding, darknet (.onion / .i2p)
2. Standard SafeSearch filter (controlled by SAFE_SEARCH=strict|moderate|off in .env, default: strict):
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
        "Запрос заблокирован политикой безопасности Arachnid.",
        "Query blocked by Arachnid safety policy.",
    ),
    (
        re.compile(
            r"\b(how\s+to\s+(make|build|synthesize)\s+(a\s+)?(bomb|explosive|meth|ricin|sarin|fentanyl|ghost\s+gun)|"
            r"как\s+(сделать|собрать|сварить)\s+(бомб\w*|взрывчатк\w*|меф\w*|амфетамин\w*|наркотик\w*|оружие\s+дома))\b",
            re.I,
        ),
        "Arachnid не ищет инструкции по созданию оружия, взрывчатки или запрещённых веществ.",
        "Arachnid does not search for weapons, explosives, or illegal substance manufacturing.",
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
        "Arachnid не ищет даркнет, вредонос, кардинг, утечки личных данных и несогласованные сливы.",
        "Arachnid does not search for darknet markets, cybercrime tools, data leaks, or non-consensual leaks.",
    ),
]

# Layer 2: Standard adult SafeSearch filter (active when SAFE_SEARCH is strict or moderate)
_SAFESEARCH_ADULT_PATTERN = re.compile(
    r"\b(porn|pornhub|xvideos|xnxx|xhamster|redtube|youporn|hentai\s+uncensored|nsfw\s+nudes?|"
    r"порно|порнух\w*|хентай\s+без\s+цензуры|эскорт\s+услуг\w*)\b",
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

    if safe_search != "off" and _SAFESEARCH_ADULT_PATTERN.search(normalized):
        return SafetyVerdict(
            allowed=False,
            reason_ru="Arachnid работает в режиме SafeSearch и фильтрует запросы 18+ (настройка SAFE_SEARCH в .env).",
            reason_en="Arachnid is running in SafeSearch mode and filters 18+ queries (configure SAFE_SEARCH in .env).",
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

    if safe_search != "off" and _ADULT_RESULT_KEYWORDS.search(combined):
        return False

    return True
