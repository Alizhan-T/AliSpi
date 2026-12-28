"""Typed domain models for crawl requests, results, and WebSocket events."""

from __future__ import annotations

from typing import Any, Literal
from pydantic import BaseModel, Field

SourceKind = Literal["github", "video", "article"]
TargetLang = Literal["ru", "en"]


class CrawlRequest(BaseModel):
    query: str = Field(..., min_length=1, max_length=400)
    target_lang: TargetLang = "ru"
    languages: list[str] = Field(default_factory=lambda: ["EN", "ZH", "JA", "DE", "KO", "RU"])
    sources: list[SourceKind] = Field(default_factory=lambda: ["github", "video", "article"])
    max_results: int = Field(default=12, ge=3, le=24)
    deep_crawl: bool = True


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
    extra: dict[str, Any] = Field(default_factory=dict)


class CrawlResult(BaseModel):
    """Enriched and translated result delivered to clients."""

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
    meta: str = ""
    extra: dict[str, Any] = Field(default_factory=dict)


class CrawlResponse(BaseModel):
    query: str
    target_lang: TargetLang
    expanded_queries: dict[str, str]
    summary: str
    llm_provider: str
    elapsed_seconds: float
    results: list[CrawlResult]
