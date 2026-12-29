"""Decides which specialist sources fit a query, so that cat videos do not bring arXiv papers and Stack Overflow."""

from __future__ import annotations

import re
from dataclasses import dataclass
from urllib.parse import urlparse

from .models import RawCandidate

ALL_SOURCES = frozenset({"github", "video", "forum", "paper", "article"})

# Whole words: short or easily confused with everyday words when used as prefixes
_TECH_WORDS = frozenset("""
    ai api app apps aws bash bot bots cad cli cms code cpu crm css csv devops dns docker excel flask gcc git gpt gpu
    gui html http https ide ios java js json jwt kafka linux llm llms lua mac macos ml mvp nginx nlp node npm
    oauth orm os parser pdf php pip qt rag react redis regex sdk server sql ssh ssl swift swiftui tcp ui unity unix
    unreal url ux vba vim vpn vps vue web wifi xcode xml yaml
    ии апи бот боты гит код кода коду сайт сайта сайты сервер сервера софт
""".split())
_TECH_PREFIXES = tuple("""
    algorithm android angular arduino async backend blockchain compil comput crawler cyber database debug deploy develop
    django embedded encrypt esp32 fastapi firebase firmware flutter framework frontend github gitlab golang javascript
    jupyter kotlin kubernetes laravel microservice mongodb mysql neural nextjs numpy opencv opensource pandas postgres
    programm pytest python pytorch raspberry repositor scrap script shader software sqlite tensorflow terraform typescript
    webassembly webgl websocket wordpress
    алгоритм андроид архитектура бэкенд верстк видеокарт деплой джанго искусственн компилятор кибербез крипт линукс
    микросервис нейро парс питон приложени программир программист разработ репозитор скрипт телеграм фреймворк фронтенд шейдер
""".split())
_SCIENCE_WORDS = frozenset("dna rna thesis днк рнк наука науки вирус".split())
_SCIENCE_PREFIXES = tuple("""
    astro biolog cancer chemi clinical climate cognitive disease diabet economics epidem experiment physics genetic genom
    hypothes mathemat medic molecul neuro peer-review pharma psycholog quantum research scien sociolog statistic
    studies theor therap vaccin
    астро биолог болезн вакцин генет гипотез диабет исследован квант климат клинич лекарств математ медицин молекул
    научн нейробиол педагог психолог социолог статист теори терап физик хими экономическ эксперимент эпидем
""".split())
_CODE_SHAPE = re.compile(r"[A-Za-z]\+\+|\b[A-Za-z]#|\b\w+\.(?:js|py|sh)\b|\w_\w|::|\(\)")

_TECH_HOSTS = ("stackoverflow.com", "stackexchange.com", "news.ycombinator.com", "habr.com", "dev.to", "qiita.com")


@dataclass(frozen=True)
class Topic:
    technical: bool
    scientific: bool

    @property
    def everyday(self) -> bool:
       return not (self.technical or self.scientific)


def classify(queries: list[str]) -> Topic:
    """Look at every language version of the query; one clear sign is enough."""
    technical = scientific = False
    for query in queries:
       words = re.findall(r"[^\W_]+", query.lower())
       technical |= bool(_CODE_SHAPE.search(query)) or any(w in _TECH_WORDS or w.startswith(_TECH_PREFIXES) for w in words)
       scientific |= any(w in _SCIENCE_WORDS or w.startswith(_SCIENCE_PREFIXES) for w in words)
    return Topic(technical, scientific)


def fitting_sources(sources: list[str], topic: Topic) -> set[str]:
    """Drop specialist sources that do not fit. A hand-picked set of sources is always respected."""
    chosen = set(sources)
    if chosen != ALL_SOURCES:
       return chosen
    if not topic.technical:
       chosen.discard("github")
    if topic.everyday:
       chosen.discard("paper")
    return chosen


def is_tech_community(cand: RawCandidate) -> bool:
    host = (urlparse(cand.url).hostname or "").lower()
    return any(host == site or host.endswith("." + site) for site in _TECH_HOSTS)
