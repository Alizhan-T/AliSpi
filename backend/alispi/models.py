"""Typed domain models for AliSpi (multilingual, Deep Research, graph, Q&A)."""

from __future__ import annotations

from typing import Any, Literal
from pydantic import BaseModel, Field

SourceKind = Literal["github", "video", "forum", "paper", "article"]
TargetLang = Literal["ru", "en"]


class CrawlRequest(BaseModel):
    query: str = Field(..., min_length=1, max_length=400)
    target_lang: TargetLang = "ru"
    languages: list[str] = Field(default_factory=lambda: ["AUTO"])  # AUTO: language of the query + English
    sources: list[SourceKind] = Field(default_factory=lambda: ["github", "video", "forum", "paper", "article"])
    max_results: int = Field(default=15, ge=3, le=30)
    deep_crawl: bool = True
    deep_research: bool = False  # 2-wave iterative follow-up crawl
    save_to_folder: bool = True
    download_videos: bool = True
    browser_mode: bool = False  # drive the real installed browsers in visible windows
    save_code: bool = True
    max_videos: int = Field(default=3, ge=0, le=20)  # how many videos to download
    allow_adult: bool = False  # the user confirmed being 18+; unlocks only explicitly adult queries


class RawCandidate(BaseModel):
    """Unprocessed candidate discovered from a search connector."""

    id: str
    type: SourceKind
    lang: str
    source: str
    url: str
    title: str
    snippet: str = ""
    meta: str = ""
    wave: int = 1
    extra: dict[str, Any] = Field(default_factory=dict)


class CrawlResult(BaseModel):
    """Enriched, highlighted, and translated result delivered to clients."""

    id: str
    type: SourceKind
    original_lang: str
    target_lang: TargetLang
    source: str
    url: str
    original_title: str
    original_snippet: str
    translated_title: str
    translated_snippet: str
    highlights: list[str] = Field(default_factory=list)
    wave: int = 1
    meta: str = ""
    extra: dict[str, Any] = Field(default_factory=dict)


class CrawlResponse(BaseModel):
    session_id: str = ""
    query: str
    target_lang: TargetLang
    expanded_queries: dict[str, str]
    followup_query: str = ""
    summary: str
    llm_provider: str
    elapsed_seconds: float
    waves_completed: int = 1
    export_path: str = ""
    videos_downloaded: int = 0
    results: list[CrawlResult]


class AskRequest(BaseModel):
    session_id: str = ""
    question: str = Field(..., min_length=1, max_length=400)
    target_lang: TargetLang = "ru"


class AskResponse(BaseModel):
    question: str
    answer: str
    citations: list[dict[str, str]] = Field(default_factory=list)
    llm_provider: str = "none"
