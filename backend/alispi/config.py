"""Runtime and environment configuration (Zero-Key + BYOK Open-Source ready)."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Literal

from dotenv import load_dotenv
from pydantic import BaseModel, Field

# Load .env from repo root if present (the standalone app passes its location explicitly)
_REPO_ROOT = Path(__file__).resolve().parents[2]
load_dotenv(os.getenv("ALISPI_ENV_FILE") or _REPO_ROOT / ".env", override=False)

ProviderKind = Literal["none", "gemini", "openai", "ollama"]
SafeSearchMode = Literal["strict", "moderate", "off"]


def _parse_safe_search() -> SafeSearchMode:
    raw = os.getenv("SAFE_SEARCH", "strict").strip().lower()
    if raw in ("strict", "moderate", "off"):
        return raw  # type: ignore[return-value]
    return "strict"


class RuntimeConfig(BaseModel):
    """Mutable runtime configuration supporting zero-key mode and BYOK providers."""

    host: str = Field(default_factory=lambda: os.getenv("ALISPI_HOST", "127.0.0.1"))
    port: int = Field(default_factory=lambda: int(os.getenv("ALISPI_PORT", "8765")))

    # Optional BYOK LLM credentials (leave empty for free zero-key mode)
    gemini_api_key: str = Field(default_factory=lambda: os.getenv("GEMINI_API_KEY", "").strip())
    gemini_model: str = Field(default_factory=lambda: os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite").strip())

    openai_api_key: str = Field(default_factory=lambda: os.getenv("OPENAI_API_KEY", "").strip())
    openai_base_url: str = Field(
        default_factory=lambda: os.getenv("OPENAI_BASE_URL", "https://api.openai.com/v1").strip().rstrip("/")
    )
    openai_model: str = Field(default_factory=lambda: os.getenv("OPENAI_MODEL", "gpt-4o-mini").strip())

    ollama_url: str = Field(default_factory=lambda: os.getenv("OLLAMA_URL", "http://127.0.0.1:11434").strip().rstrip("/"))
    ollama_model: str = Field(default_factory=lambda: os.getenv("OLLAMA_MODEL", "").strip())

    # Optional search enhancers
    github_token: str = Field(default_factory=lambda: os.getenv("GITHUB_TOKEN", "").strip())
    searxng_url: str = Field(default_factory=lambda: os.getenv("SEARXNG_URL", "").strip().rstrip("/"))
    tavily_api_key: str = Field(default_factory=lambda: os.getenv("TAVILY_API_KEY", "").strip())

    # Crawl defaults & safety
    default_target_lang: Literal["ru", "en"] = "ru"
    default_languages: list[str] = Field(default_factory=lambda: ["EN", "ZH", "JA", "DE", "KO", "RU"])
    http_timeout: float = 8.0
    safe_search: SafeSearchMode = Field(default_factory=_parse_safe_search)
    max_video_downloads: int = Field(
        default_factory=lambda: max(1, min(20, int(os.getenv("MAX_VIDEO_DOWNLOADS", "3") or "3")))
    )
    export_dir: str = Field(
        default_factory=lambda: os.getenv("ALISPI_EXPORT_DIR", str(Path.home() / "Desktop" / "AliSpi")).strip()
    )
    browser_profile_dir: str = Field(
        default_factory=lambda: os.getenv(
            "ALISPI_BROWSER_PROFILES", str(Path.home() / "Library" / "Application Support" / "AliSpi" / "browsers")
        ).strip()
    )
    blocked_domains: list[str] = Field(
        default_factory=lambda: [
            d.strip().lower()
            for d in os.getenv("BLOCKED_DOMAINS", "").split(",")
            if d.strip()
        ]
    )

    @property
    def active_llm_provider(self) -> ProviderKind:
        if self.gemini_api_key:
            return "gemini"
        if self.openai_api_key:
            return "openai"
        if self.ollama_model:
            return "ollama"
        return "none"

    def public_status(self) -> dict:
        """Safe status payload without leaking secrets."""
        return {
            "llm_provider": self.active_llm_provider,
            "gemini_configured": bool(self.gemini_api_key),
            "gemini_model": self.gemini_model,
            "openai_configured": bool(self.openai_api_key),
            "openai_base_url": self.openai_base_url,
            "openai_model": self.openai_model,
            "ollama_configured": bool(self.ollama_model),
            "ollama_url": self.ollama_url,
            "ollama_model": self.ollama_model,
            "github_token_configured": bool(self.github_token),
            "searxng_configured": bool(self.searxng_url),
            "tavily_configured": bool(self.tavily_api_key),
            "default_target_lang": self.default_target_lang,
            "default_languages": self.default_languages,
            "safe_search": self.safe_search != "off",
            "safe_search_mode": self.safe_search,
            "export_dir": self.export_dir,
        }


class ConfigUpdateRequest(BaseModel):
    gemini_api_key: str | None = None
    gemini_model: str | None = None
    openai_api_key: str | None = None
    openai_base_url: str | None = None
    openai_model: str | None = None
    ollama_url: str | None = None
    ollama_model: str | None = None
    github_token: str | None = None
    searxng_url: str | None = None
    tavily_api_key: str | None = None


config = RuntimeConfig()
