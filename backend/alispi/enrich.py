"""Completes the finds before they are saved: project facts and code, open-access PDFs, full article texts, covers."""

from __future__ import annotations

import asyncio
import html as html_lib
import json
import logging
import re
import time
import urllib.parse
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import httpx

from .config import RuntimeConfig
from .deeper import Page, Visitor, other_parts
from .models import CrawlResult, RawCandidate
from .sources.fetcher import DEFAULT_HEADERS

log = logging.getLogger("uvicorn.error")

MAX_CODE_BYTES = 60 * 1024**2
MAX_PDF_BYTES = 50 * 1024**2
MAX_IMAGE_BYTES = 6 * 1024**2
MAX_HTML_BYTES = 6 * 1024**2
TOTAL_SECONDS = 60
HURRY_SECONDS = 6

_INSTALL_RE = re.compile(
    r"^\s*(?:\$\s*)?((?:python3? -m )?pip3? install |uv (?:pip install|add|tool install) |uvx |pipx install |npm (?:install|i) |npx |pnpm add |yarn add |"
    r"brew install |docker (?:run|pull|compose) |cargo install |go install |conda install |curl [^\n]*\| ?(?:ba)?sh)[^\n]*",
    re.M,
)
_KEY_RE = re.compile(r"\b[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)*_(?:API_KEY|TOKEN|SECRET|ACCESS_KEY)\b")


async def _download(client: httpx.AsyncClient, url: str, limit: int, headers: dict[str, str] | None = None) -> tuple[bytes, str]:
    """The body and its content type, or nothing when the file is missing or larger than the limit."""
    try:
        async with client.stream("GET", url, headers=headers or DEFAULT_HEADERS, timeout=httpx.Timeout(20, connect=8)) as resp:
            if resp.status_code != 200 or int(resp.headers.get("content-length") or 0) > limit:
                return b"", ""
            parts: list[bytes] = []
            size = 0
            async for chunk in resp.aiter_bytes():
                size += len(chunk)
                if size > limit:
                    return b"", ""
                parts.append(chunk)
            return b"".join(parts), resp.headers.get("content-type", "").lower()
    except (httpx.HTTPError, ValueError):
        return b"", ""


# --- Projects -----------------------------------------------------------------------------------------------------------


def repo_facts(repo: dict[str, Any]) -> dict[str, Any]:
    """The part of GitHub's answer that helps to decide whether a project is worth trying."""
    return {
        "stars": repo.get("stargazers_count") or 0,
        "forks": repo.get("forks_count") or 0,
        "language": repo.get("language") or "",
        "license": (repo.get("license") or {}).get("spdx_id") or "",
        "pushed_at": repo.get("pushed_at") or "",
        "created_at": repo.get("created_at") or "",
        "archived": bool(repo.get("archived")),
        "homepage": repo.get("homepage") or "",
        "size_kb": repo.get("size") or 0,
    }


def project_state(facts: dict[str, Any], now: datetime | None = None) -> str:
    """alive, slow, abandoned, archived or unknown, judged by the last change to the code."""
    if facts.get("archived"):
        return "archived"
    try:
        pushed = datetime.fromisoformat(str(facts.get("pushed_at")).replace("Z", "+00:00"))
    except ValueError:
        return "unknown"
    days = ((now or datetime.now(timezone.utc)) - pushed).days
    return "alive" if days <= 90 else "slow" if days <= 365 else "abandoned"


def readme_hints(readme: str) -> dict[str, list[str]]:
    """Install commands and the names of keys the project asks for."""
    blocks = "\n".join(re.findall(r"```[^\n]*\n(.*?)```", readme, re.S)) or readme
    blocks = re.sub(r"[ \t]*\\[ \t]*\n\s*", " ", blocks)  # one command written on several lines
    commands = [re.sub(r"^\s*\$\s*", "", m.group(0)).strip() for m in _INSTALL_RE.finditer(blocks)]
    install = [re.sub(r"\s{2,}#", "  #", c) for c in commands if len(c) <= 300]
    return {
        "install": list(dict.fromkeys(install))[:3],
        "keys": list(dict.fromkeys(_KEY_RE.findall(readme)))[:6],
    }


async def _project(client: httpx.AsyncClient, cfg: RuntimeConfig, r: CrawlResult, folder: Path, save_code: bool) -> None:
    match = re.match(r"https?://(?:www\.)?github\.com/([\w.-]+/[\w.-]+)", r.url)
    if not match:
        return
    name = match.group(1).removesuffix(".git")
    if "pushed_at" not in r.extra:
        headers = {"Accept": "application/vnd.github+json", "User-Agent": "AliSpi"}
        if cfg.github_token:
            headers["Authorization"] = f"Bearer {cfg.github_token}"
        body, _ = await _download(client, f"https://api.github.com/repos/{name}", 2 * 1024**2, headers)
        if body:
            r.extra.update(repo_facts(json.loads(body)))
    for file in ("README.md", "readme.md", "README.rst"):
        body, _ = await _download(client, f"https://raw.githubusercontent.com/{name}/HEAD/{file}", 2 * 1024**2)
        if body:
            readme = body.decode("utf-8", errors="replace")
            r.extra.update(readme_hints(readme))
            r.extra["readme"] = readme
            break
    if save_code and r.extra.get("size_kb", 0) * 1024 > MAX_CODE_BYTES * 3:  # GitHub counts the history too, the archive is smaller
        r.extra["code_too_big"] = True
    elif save_code:
        body, _ = await _download(client, f"https://codeload.github.com/{name}/zip/HEAD", MAX_CODE_BYTES)
        if body.startswith(b"PK"):
            folder.mkdir(parents=True, exist_ok=True)
            target = folder / f"{name.split('/')[-1]}.zip"
            target.write_bytes(body)  # saved for reading, never unpacked or run
            r.extra["code_file"] = target
        else:
            r.extra["code_too_big"] = r.extra.get("size_kb", 0) * 1024 > MAX_CODE_BYTES


async def _model(client: httpx.AsyncClient, r: CrawlResult) -> None:
    body, _ = await _download(client, "https://huggingface.co/api/models/" + r.url.split("huggingface.co/", 1)[-1], 4 * 1024**2)
    if not body:
        return
    data = json.loads(body)
    tags = data.get("tags") or []
    r.extra.update({
        "license": next((t.split(":", 1)[1] for t in tags if t.startswith("license:")), ""),
        "pushed_at": data.get("lastModified") or "",
        "parameters": (data.get("safetensors") or {}).get("total") or 0,
        "bytes": data.get("usedStorage") or 0,
        "task": data.get("pipeline_tag") or "",
    })


# --- Papers ------------------------------------------------------------------------------------------------------------


async def _paper(client: httpx.AsyncClient, r: CrawlResult, folder: Path, name: str) -> None:
    pdf = str(r.extra.get("pdf") or (r.url if urllib.parse.urlparse(r.url).path.lower().endswith(".pdf") else ""))
    if not pdf.startswith("http"):
        # Journals and university libraries name the open PDF in the page itself, for search engines
        page, kind = await _download(client, r.url, MAX_HTML_BYTES)
        tag = re.search(r"<meta[^>]+citation_pdf_url[^>]*>", page.decode("utf-8", errors="replace"), re.I) if "html" in kind else None
        address = re.search(r"content=[\"']([^\"']+)", tag.group(0)) if tag else None
        if not address:
            return
        pdf = urllib.parse.urljoin(r.url, html_lib.unescape(address.group(1)))
    body, _ = await _download(client, pdf, MAX_PDF_BYTES)
    if body[:1024].lstrip().startswith(b"%PDF"):  # some publishers answer with a web page instead
        folder.mkdir(parents=True, exist_ok=True)
        target = folder / f"{name}.pdf"
        target.write_bytes(body)
        r.extra["pdf_file"] = target


# --- Articles ----------------------------------------------------------------------------------------------------------


def read_article(html: str, url: str) -> dict[str, str]:
    """Title, author, date and the text itself, without menus and advertising."""
    import trafilatura

    text = trafilatura.extract(
        html, url=url, output_format="markdown", include_comments=False, include_images=False, include_links=False, favor_precision=True
    ) or ""
    text = re.sub(r"<su[pb]>.*?</su[pb]>|\\?\[\d+\\?\]", "", text)  # marks of footnotes
    meta = trafilatura.extract_metadata(html, default_url=url)
    return {
        "text": text.strip(),
        "author": (getattr(meta, "author", None) or "").strip()[:120],
        "date": (getattr(meta, "date", None) or "").strip(),
        "image": (getattr(meta, "image", None) or "").strip(),
        "site": (getattr(meta, "sitename", None) or "").strip()[:60],
    }


async def _image(client: httpx.AsyncClient, url: str, folder: Path, name: str) -> Path | None:
    if not url.startswith("http"):
        return None
    body, kind = await _download(client, url, MAX_IMAGE_BYTES)
    ending = next((e for t, e in (("jpeg", ".jpg"), ("png", ".png"), ("webp", ".webp"), ("gif", ".gif")) if t in kind), "")
    if not body or not ending:
        return None
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / f"{name}{ending}"
    target.write_bytes(body)
    return target


async def _wikipedia(client: httpx.AsyncClient, r: CrawlResult | RawCandidate, host: str) -> None:
    """Wikipedia gives its text through an interface of its own and asks programs to use it."""
    title = urllib.parse.unquote(urllib.parse.urlparse(r.url).path.removeprefix("/wiki/"))
    query = urllib.parse.urlencode({
        "action": "query", "prop": "extracts", "explaintext": 1, "exsectionformat": "wiki", "redirects": 1, "format": "json", "titles": title,
    })
    body, _ = await _download(
        client, f"https://{host}/w/api.php?{query}", MAX_HTML_BYTES, {"User-Agent": "AliSpi/0.4 (https://github.com/Alizhan-T/AliSpi)"}
    )
    pages = json.loads(body)["query"]["pages"] if body else {}
    text = next((str(p.get("extract") or "") for p in pages.values()), "")
    if text:
        text = text.replace("\u0301", "")  # stress marks get in the way of searching
        text = re.sub(r" \((?:[^()]|\([^()]*\))*\b(?:греч|лат|англ|нем|фр|Greek|Latin)\b(?:[^()]|\([^()]*\))*\)", "", text, count=1)
        r.extra["intro"] = text.split("\n", 1)[0][:420]
        r.extra["page_text"] = re.sub(r"^(=+) *(.+?) *=+$", lambda m: f"{'#' * len(m[1])} {m[2]}", text, flags=re.M)


async def read_whole(client: httpx.AsyncClient, item: CrawlResult | RawCandidate, visitor: Visitor, page: Page | None = None) -> Page | None:
    """Reads an article to its end, all its pages, into item.extra. Returns the first page, for the links in it."""
    host = urllib.parse.urlparse(item.url).hostname or ""
    if host.endswith(".wikipedia.org"):
        await _wikipedia(client, item, host)
        item.extra["read"] = bool(item.extra.get("page_text"))
        return None
    page = page or await visitor.open(item.url, MAX_HTML_BYTES)
    if not page:
        return None
    found = await asyncio.to_thread(read_article, page.html, page.url)
    text, parts = found["text"], 1
    if len(text) > 200:
        text, parts = await other_parts(visitor, page, lambda html, url: read_article(html, url)["text"], text)
    if len(text) > len(str(item.extra.get("page_text") or "")):
        item.extra["page_text"] = text
    item.extra.update({k: found[k] for k in ("author", "date", "site") if found[k]})
    if parts > 1:
        item.extra["parts"] = parts
    if found["image"]:
        item.extra["image"] = urllib.parse.urljoin(page.url, found["image"])
    item.extra["read"] = True
    return page


async def _article(client: httpx.AsyncClient, r: CrawlResult, images: Path, name: str, visitor: Visitor) -> None:
    if not r.extra.get("read"):
        await read_whole(client, r, visitor)
    if r.extra.get("image"):
        r.extra["image_file"] = await _image(client, str(r.extra["image"]), images, name)


async def _video(client: httpx.AsyncClient, r: CrawlResult, images: Path, name: str) -> None:
    if video_id := r.extra.get("video_id"):
        r.extra["image_file"] = await _image(client, f"https://i.ytimg.com/vi/{video_id}/hqdefault.jpg", images, name)


async def enrich_results(
    client: httpx.AsyncClient,
    cfg: RuntimeConfig,
    results: list[CrawlResult],
    names: dict[str, str],
    folders: dict[str, Path],
    save_code: bool = True,
    enough: asyncio.Event | None = None,
) -> None:
    """Every find is completed on its own, so one slow or broken site never spoils the rest."""
    limit = asyncio.Semaphore(8)
    visitor = Visitor(client)

    async def _one(r: CrawlResult) -> None:
        async with limit:
            try:
                name = names[r.id]
                cover = re.sub(r"[^\w-]", "", r.id, flags=re.A) or "cover"  # plain names survive being sent to other systems
                if r.type == "github" and "huggingface.co" in r.url:
                    await _model(client, r)
                elif r.type == "github":
                    await _project(client, cfg, r, folders["github"] / name, save_code)
                elif r.type == "paper":
                    await _paper(client, r, folders["paper"], name)
                elif r.type == "video":
                    await _video(client, r, folders["images"], cover)
                elif r.type == "article":
                    await _article(client, r, folders["images"], cover, visitor)
            except Exception as exc:
                log.warning("Could not complete %s: %s", urllib.parse.urlparse(r.url).hostname, type(exc).__name__)

    tasks = [asyncio.create_task(_one(r)) for r in results]
    try:
        began = time.monotonic()
        while (busy := [t for t in tasks if not t.done()]) and time.monotonic() - began < TOTAL_SECONDS:
            if enough and enough.is_set():  # the user is waiting for the report: only what is almost here
                await asyncio.wait(busy, timeout=HURRY_SECONDS)
                break
            await asyncio.wait(busy, timeout=0.5)
    finally:  # too late, or the user pressed Stop: wait() leaves its tasks running
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
