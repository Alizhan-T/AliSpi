"""Translation, query expansion, and cross-lingual synthesis (Zero-Key + BYOK LLM)."""

from __future__ import annotations

import asyncio
import json
import re
from typing import Any

import httpx

from .config import RuntimeConfig
from .models import CrawlResult, TargetLang

LANG_TO_GT = {
    "EN": "en",
    "RU": "ru",
    "ZH": "zh-CN",
    "JA": "ja",
    "DE": "de",
    "KO": "ko",
    "ES": "es",
    "FR": "fr",
}

LANG_NAMES = {
    "EN": "English",
    "RU": "Russian",
    "ZH": "Simplified Chinese",
    "JA": "Japanese",
    "DE": "German",
    "KO": "Korean",
    "ES": "Spanish",
    "FR": "French",
}


class TranslatorSynthesizer:
    """Handles fast async translation and optional BYOK LLM query expansion & synthesis."""

    def __init__(self, cfg: RuntimeConfig, client: httpx.AsyncClient) -> None:
        self.cfg = cfg
        self.client = client
        self._gt_sem = asyncio.Semaphore(8)
        self._cache: dict[tuple[str, str], str] = {}

    async def translate_text(self, text: str, target_lang: str, source_lang: str = "auto") -> str:
        """Translate text via Google Translate free endpoint with caching and graceful fallback."""
        cleaned = (text or "").strip()
        if not cleaned:
            return ""

        gt_target = LANG_TO_GT.get(target_lang.upper(), target_lang.lower())
        gt_source = "auto" if source_lang == "auto" else LANG_TO_GT.get(source_lang.upper(), source_lang.lower())
        if gt_source == gt_target:
            return cleaned

        cache_key = (cleaned[:800], gt_target)
        if cache_key in self._cache:
            return self._cache[cache_key]

        # Keep chunks reasonable for GET endpoint
        snippet = cleaned[:1400]
        async with self._gt_sem:
            try:
                resp = await self.client.get(
                    "https://translate.googleapis.com/translate_a/single",
                    params={
                        "client": "gtx",
                        "sl": gt_source,
                        "tl": gt_target,
                        "dt": "t",
                        "q": snippet,
                    },
                    timeout=6.0,
                )
                if resp.status_code == 200:
                    payload = resp.json()
                    if isinstance(payload, list) and payload and isinstance(payload[0], list):
                        translated = "".join(
                            part[0] for part in payload[0] if isinstance(part, list) and part and isinstance(part[0], str)
                        ).strip()
                        if translated:
                            self._cache[cache_key] = translated
                            return translated
            except Exception:
                pass
        return cleaned

    async def expand_queries(self, query: str, languages: list[str]) -> dict[str, str]:
        """Expand the user's query into each requested language in parallel."""
        langs = [lang.upper() for lang in languages if lang.upper() in LANG_TO_GT]
        if not langs:
            langs = ["EN", "RU"]

        # Try BYOK LLM first for domain-idiomatic search phrasing
        if self.cfg.active_llm_provider != "none":
            llm_result = await self._llm_expand_queries(query, langs)
            if llm_result:
                return llm_result

        # Zero-Key fast parallel translation fallback
        async def _one(code: str) -> tuple[str, str]:
            translated = await self.translate_text(query, code)
            return code, translated or query

        pairs = await asyncio.gather(*(_one(code) for code in langs))
        return dict(pairs)

    async def synthesize_summary(
        self,
        query: str,
        target_lang: TargetLang,
        results: list[CrawlResult],
    ) -> str:
        """Synthesize a concise cross-lingual summary from all captured results."""
        if not results:
            return (
                "Не удалось найти доступные источники по этому запросу. Попробуй переформулировать запрос или проверить подключение к интернету."
                if target_lang == "ru"
                else "No reachable sources were found for this query. Try rephrasing or checking your internet connection."
            )

        if self.cfg.active_llm_provider != "none":
            llm_summary = await self._llm_synthesize(query, target_lang, results)
            if llm_summary:
                return llm_summary

        return self._extractive_summary(query, target_lang, results)

    def _extractive_summary(self, query: str, target_lang: TargetLang, results: list[CrawlResult]) -> str:
        langs_used = sorted({r.original_lang for r in results})
        gh = [r for r in results if r.type == "github"]
        vids = [r for r in results if r.type == "video"]
        arts = [r for r in results if r.type == "article"]

        lang_str = ", ".join(langs_used)
        if target_lang == "ru":
            parts = [
                f"Паук собрал {len(results)} материалов по запросу «{query}» из {len(langs_used)} языковых сегментов ({lang_str})."
            ]
            if gh:
                top_gh = ", ".join(f"{r.original_title} [{r.original_lang}]" for r in gh[:2])
                parts.append(f"GitHub ({len(gh)}): выделяются {top_gh}.")
            if vids:
                top_v = vids[0]
                parts.append(f"Видео ({len(vids)}): например, «{top_v.translated_title}» [{top_v.original_lang}].")
            if arts:
                top_a = arts[0]
                parts.append(f"Статьи и доки ({len(arts)}): в том числе «{top_a.translated_title}» ({top_a.source}, [{top_a.original_lang}]).")
            return " ".join(parts)

        parts = [
            f"Captured {len(results)} sources for \"{query}\" across {len(langs_used)} language segments ({lang_str})."
        ]
        if gh:
            top_gh = ", ".join(f"{r.original_title} [{r.original_lang}]" for r in gh[:2])
            parts.append(f"GitHub ({len(gh)}): highlights include {top_gh}.")
        if vids:
            top_v = vids[0]
            parts.append(f"Videos ({len(vids)}): e.g. \"{top_v.translated_title}\" [{top_v.original_lang}].")
        if arts:
            top_a = arts[0]
            parts.append(f"Articles ({len(arts)}): including \"{top_a.translated_title}\" ({top_a.source}, [{top_a.original_lang}]).")
        return " ".join(parts)

    async def _llm_expand_queries(self, query: str, langs: list[str]) -> dict[str, str] | None:
        lang_desc = ", ".join(f"{c} ({LANG_NAMES.get(c, c)})" for c in langs)
        prompt = (
            "You are a multilingual search query planner. Convert the user's search request into concise, "
            f"idiomatic web search queries for each of these language codes: {lang_desc}.\n"
            f"User query: {query}\n"
            "Return ONLY a valid JSON object mapping each uppercase language code to its search query string. "
            "No markdown fences or extra text."
        )
        raw = await self._call_llm(prompt, max_tokens=300)
        if not raw:
            return None
        parsed = _extract_json_object(raw)
        if not parsed:
            return None
        out: dict[str, str] = {}
        for code in langs:
            val = parsed.get(code) or parsed.get(code.lower())
            if isinstance(val, str) and val.strip():
                out[code] = val.strip()
        return out if len(out) >= max(1, len(langs) // 2) else None

    async def _llm_synthesize(
        self,
        query: str,
        target_lang: TargetLang,
        results: list[CrawlResult],
    ) -> str | None:
        out_lang_name = "Russian" if target_lang == "ru" else "English"
        digest_lines = []
        for r in results[:12]:
            digest_lines.append(
                f"- [{r.type.upper()} | {r.original_lang} | {r.source}] {r.translated_title}: {r.translated_snippet[:240]}"
            )
        digest = "\n".join(digest_lines)
        prompt = (
            f"You are Arachnid, a cross-lingual research synthesizer. Write a concise, high-signal 3–4 sentence summary "
            f"in {out_lang_name} answering the user's query based on the crawled sources below. "
            f"Cite original language tags like [JA], [ZH], [EN], [DE] when referencing insights. Plain text only.\n\n"
            f"User query: {query}\n\nSources:\n{digest}"
        )
        return await self._call_llm(prompt, max_tokens=420)

    async def _call_llm(self, prompt: str, max_tokens: int = 350) -> str | None:
        provider = self.cfg.active_llm_provider
        try:
            if provider == "gemini":
                url = (
                    f"https://generativelanguage.googleapis.com/v1beta/models/"
                    f"{self.cfg.gemini_model}:generateContent"
                )
                resp = await self.client.post(
                    url,
                    params={"key": self.cfg.gemini_api_key},
                    json={
                        "contents": [{"parts": [{"text": prompt}]}],
                        "generationConfig": {"maxOutputTokens": max_tokens, "temperature": 0.3},
                    },
                    timeout=14.0,
                )
                if resp.status_code == 200:
                    data = resp.json()
                    parts = data.get("candidates", [{}])[0].get("content", {}).get("parts", [])
                    text = "".join(p.get("text", "") for p in parts).strip()
                    return text or None

            elif provider == "openai":
                resp = await self.client.post(
                    f"{self.cfg.openai_base_url}/chat/completions",
                    headers={"Authorization": f"Bearer {self.cfg.openai_api_key}"},
                    json={
                        "model": self.cfg.openai_model,
                        "messages": [{"role": "user", "content": prompt}],
                        "max_tokens": max_tokens,
                        "temperature": 0.3,
                    },
                    timeout=16.0,
                )
                if resp.status_code == 200:
                    data = resp.json()
                    text = data.get("choices", [{}])[0].get("message", {}).get("content", "").strip()
                    return text or None

            elif provider == "ollama":
                resp = await self.client.post(
                    f"{self.cfg.ollama_url}/api/chat",
                    json={
                        "model": self.cfg.ollama_model,
                        "messages": [{"role": "user", "content": prompt}],
                        "stream": False,
                    },
                    timeout=25.0,
                )
                if resp.status_code == 200:
                    data = resp.json()
                    text = data.get("message", {}).get("content", "").strip()
                    return text or None
        except Exception:
            return None
        return None


def _extract_json_object(raw: str) -> dict[str, Any] | None:
    text = raw.strip()
    text = re.sub(r"^```(?:json)?\s*", "", text)
    text = re.sub(r"\s*```$", "", text)
    try:
        obj = json.loads(text)
        return obj if isinstance(obj, dict) else None
    except Exception:
        match = re.search(r"\{.*\}", text, re.S)
        if not match:
            return None
        try:
            obj = json.loads(match.group(0))
            return obj if isinstance(obj, dict) else None
        except Exception:
            return None
