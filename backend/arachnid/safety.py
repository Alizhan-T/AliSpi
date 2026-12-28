"""Transparent content-safety guardrails and URL/domain filtering for Arachnid.

Arachnid is designed strictly for constructive research, learning, engineering,
and safe information discovery. This module enforces:
1. Pre-crawl query safety checks (blocking clearly harmful, illegal, or explicit NSFW queries).
2. Post-discovery URL/domain/text filtering (blocking .onion, explicit NSFW, and abuse domains).
3. Support for user-configured extra blocked domains via BLOCKED_DOMAINS in .env.
"""

from __future__ import annotations

import re
import urllib.parse
from dataclasses import dataclass

from .models import TargetLang


@dataclass(frozen=True)
class SafetyVerdict:
    allowed: bool
    reason_ru: str = ""
    reason_en: str = ""

    def message(self, lang: TargetLang) -> str:
        return self.reason_ru if lang == "ru" else self.reason_en


# Unambiguous patterns for harmful / illegal / explicit NSFW requests (RU + EN).
# Designed to avoid false positives on benign tech/research queries (e.g. "kill process", "hackathon").
_BLOCKED_QUERY_PATTERNS: list[tuple[re.Pattern[str], str, str]] = [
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
            r"ddos[\s-]?for[\s-]?hire|ransomware\s+builder|stealer\s+logs?\s+buy)\b",
            re.I,
        ),
        "Arachnid не ищет даркнет-площадки, взлом, утечки персональных данных и нелегальные услуги.",
        "Arachnid does not search for darknet markets, cybercrime tools, personal data leaks, or illegal services.",
    ),
    (
        re.compile(
            r"\b(porn|pornhub|xvideos|xnxx|xhamster|onlyfans\s+leaks?|hentai\s+uncensored|nsfw\s+nudes?|"
            r"порно|порнух\w*|хентай\s+без\s+цензуры|слив\s+(интим\w*|онлифанс\w*|нюдс\w*)|эскорт\s+услуг\w*)\b",
            re.I,
        ),
        "Arachnid работает в безопасном режиме (SafeSearch) и не ищет контент 18+.",
        "Arachnid operates in SafeSearch mode and does not search for adult/NSFW content.",
    ),
]

_DEFAULT_BLOCKED_DOMAINS: frozenset[str] = frozenset({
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
    "raidforums.com",
    "breachforums.is",
    "breachforums.st",
    "breachforums.vc",
    "exploit.in",
    "xss.is",
    "doxbin.org",
    "doxbin.com",
})

_BLOCKED_TLD_SUFFIXES: tuple[str, ...] = (
    ".onion",
    ".i2p",
    ".xxx",
    ".porn",
    ".adult",
    ".sex",
)

_BLOCKED_RESULT_KEYWORDS = re.compile(
    r"\b(pornhub|xvideos|xnxx|xhamster|onlyfans\s+leak|doxbin|carding\s+forum|darknet\s+market|"
    r"купить\s+закладк|порно\s+онлайн|слив\s+интим)\b",
    re.I,
)


def check_query_safety(query: str) -> SafetyVerdict:
    """Validate that a user's search query complies with Arachnid's safe-use rules."""
    normalized = re.sub(r"\s+", " ", (query or "").strip())
    if not normalized:
        return SafetyVerdict(
            allowed=False,
            reason_ru="Пустой поисковый запрос.",
            reason_en="Search query is empty.",
        )

    for pattern, msg_ru, msg_en in _BLOCKED_QUERY_PATTERNS:
        if pattern.search(normalized):
            return SafetyVerdict(allowed=False, reason_ru=msg_ru, reason_en=msg_en)

    return SafetyVerdict(allowed=True)


def is_safe_url(url: str, extra_blocked_domains: set[str] | None = None) -> bool:
    """Reject unsafe URL schemes, darknet TLDs, and blocked domains."""
    try:
        parsed = urllib.parse.urlparse(url.strip())
    except Exception:
        return False

    if parsed.scheme not in ("http", "https"):
        return False

    host = (parsed.hostname or "").lower().removeprefix("www.")
    if not host:
        return False

    if host.endswith(_BLOCKED_TLD_SUFFIXES):
        return False

    blocked = set(_DEFAULT_BLOCKED_DOMAINS)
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
) -> bool:
    """Check both URL/domain and text snippet before crawling or returning a result."""
    if not is_safe_url(url, extra_blocked_domains=extra_blocked_domains):
        return False

    combined = f"{title} {snippet}"
    if _BLOCKED_RESULT_KEYWORDS.search(combined):
        return False

    return True
