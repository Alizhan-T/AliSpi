"""Automatic research folder exporter: creates organized folders with Markdown notes, .webloc links, and optional MP4 videos."""

from __future__ import annotations

import asyncio
import json
import os
import re
import shutil
import sys
import time
from collections.abc import Awaitable, Callable
from datetime import datetime
from pathlib import Path
from typing import Any

from .models import CrawlResult, TargetLang


def _safe_slug(text: str, max_len: int = 42) -> str:
    cleaned = re.sub(r"[^\w\s-]", "", (text or "").strip(), flags=re.UNICODE)
    cleaned = re.sub(r"[\s_-]+", "_", cleaned).strip("_")
    return (cleaned[:max_len] or "crawl").strip("_")


def _write_webloc(path: Path, url: str) -> None:
    """Create a native macOS .webloc internet shortcut file."""
    escaped = (
        url.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )
    plist = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
        '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
        '<plist version="1.0">\n'
        "<dict>\n"
        "\t<key>URL</key>\n"
        f"\t<string>{escaped}</string>\n"
        "</dict>\n"
        "</plist>\n"
    )
    path.write_text(plist, encoding="utf-8")


STALL_SECONDS = 300
KEEP_FREE_BYTES = 2 * 1024**3  # never fill the disk completely
PROGRESS_PREFIX = "ALISPI_PROGRESS"
STARTED_MARK = "ALISPI_STARTED"

VIDEO_FAILURES = {
    "no_space": ("не хватает места на диске", "not enough disk space"),
    "live": ("идёт прямой эфир", "live broadcast"),
    "timeout": ("скачивание зависло", "download stalled"),
    "protected": ("защищено от скачивания", "DRM-protected"),
    "login": ("нужен вход на сайт", "login required"),
    "unsupported": ("сайт не поддерживается", "site not supported"),
    "error": ("ошибка сайта или сети", "site or network error"),
}


def _classify_failure(stderr: str) -> str:
    low = stderr.lower()
    if "drm" in low:
        return "protected"
    if any(mark in low for mark in ("sign in", "log in", "login", "private video", "cookies", "members-only")):
        return "login"
    if "unsupported url" in low:
        return "unsupported"
    return "error"


def _progress_fraction(line: str) -> float | None:
    """Parse a PROGRESS_PREFIX line: downloaded, exact total and estimated total bytes ("NA" when unknown)."""
    values = [float(v) if v.replace(".", "", 1).isdigit() else 0.0 for v in line.split()[1:4]]
    if len(values) < 3:
        return None
    total = values[1] or values[2]
    return min(1.0, values[0] / total) if total else None


def _tool_path() -> str:
    """PATH plus Homebrew: apps launched from Finder/Dock do not inherit it."""
    return os.pathsep.join([os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin"])


def _find_ffmpeg() -> str | None:
    """Installed ffmpeg first, then the copy that ships with imageio-ffmpeg."""
    found = shutil.which("ffmpeg", path=_tool_path())
    if found:
        return found
    try:
        import imageio_ffmpeg

        return imageio_ffmpeg.get_ffmpeg_exe()
    except Exception:
        return None


def _find_node() -> str | None:
    """YouTube hides most formats unless yt-dlp has a JavaScript runtime; Playwright already ships Node."""
    try:
        import playwright

        node = Path(playwright.__file__).parent / "driver" / "node"
        if node.exists():
            return str(node)
    except ImportError:
        pass
    return shutil.which("node", path=_tool_path())


def _video_format(can_merge: bool) -> str:
    """Up to 720p. H.264 + AAC first, because QuickTime cannot play VP9 inside MP4."""
    ready = "best[ext=mp4][height<=720]/best[height<=720]/best"
    if not can_merge:
        return ready
    return (
        "bestvideo[height<=720][vcodec^=avc1]+bestaudio[ext=m4a]/"
        f"bestvideo[height<=720][ext=mp4]+bestaudio[ext=m4a]/{ready}/bestvideo[height<=720]+bestaudio"
    )


async def _download_video_mp4(
    url: str,
    target_dir: Path,
    max_bytes: int,
    on_fraction: Callable[[float], Awaitable[None]] | None = None,
) -> str | None:
    """Download one video of any length via yt-dlp. Returns None on success, otherwise a VIDEO_FAILURES key.

    There is no total time limit: the download stops only if yt-dlp stays silent for STALL_SECONDS.
    """
    if max_bytes <= 0:
        return "no_space"
    ffmpeg = _find_ffmpeg()
    node = _find_node()
    cmd = [
        sys.executable,
        "-m",
        "yt_dlp",
        *(["--ffmpeg-location", ffmpeg] if ffmpeg else []),
        *(["--js-runtimes", f"node:{node}"] if node else []),
        "--no-playlist",
        "--no-warnings",
        "--newline",
        "--progress",
        "--progress-template",
        f"download:{PROGRESS_PREFIX} %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
        "--print",
        f"after_filter:{STARTED_MARK} %(id)s",
        "--print",
        "after_move:filepath",
        "--match-filters",
        "!is_live",  # a running broadcast never ends
        "--max-filesize",
        str(max_bytes),
        "-f",
        _video_format(can_merge=ffmpeg is not None),
        "--merge-output-format",
        "mp4",
        "-o",
        str(target_dir / "%(title).60s [%(id)s].%(ext)s"),
        url,
    ]
    saved = ""
    started = False
    errors: list[str] = []
    best = 0.0
    try:
        env = {**os.environ, "PATH": _tool_path()}
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            env=env,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
        )
        assert proc.stdout
        last_report = 0.0
        try:
            while raw := await asyncio.wait_for(proc.stdout.readline(), timeout=STALL_SECONDS):
                line = raw.decode(errors="ignore").strip()
                if line.startswith(PROGRESS_PREFIX):
                    fraction = _progress_fraction(line)
                    now = time.monotonic()
                    if fraction is not None and fraction > best and now - last_report >= 1:
                        best, last_report = fraction, now
                        if on_fraction:
                            await on_fraction(best)
                elif line.startswith(STARTED_MARK):
                    started = True
                elif line.startswith("ERROR"):
                    errors.append(line)
                elif line:
                    saved = line
            await proc.wait()
        except asyncio.TimeoutError:
            return "timeout"
        finally:
            if proc.returncode is None:  # stalled or the crawl was cancelled
                proc.kill()
        if saved and Path(saved).exists():
            return None
        if proc.returncode == 0:
            # yt-dlp exits with 0 both when --match-filters rejects a video and when --max-filesize does
            return "no_space" if started else "live"
        return _classify_failure("\n".join(errors))
    except Exception:
        return "error"


async def export_crawl_to_folder(
    base_dir: Path,
    query: str,
    target_lang: TargetLang,
    expanded_queries: dict[str, str],
    summary: str,
    results: list[CrawlResult],
    download_videos: bool = True,
    max_video_downloads: int = 3,
    on_video: Callable[[int, int, float], Awaitable[None]] | None = None,
) -> dict[str, Any]:
    """Create a structured local folder containing SUMMARY.md, results.json, notes, shortcuts, and optional MP4s."""
    stamp = datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
    folder_name = f"{stamp}_{_safe_slug(query)}"
    out_dir = base_dir.expanduser().resolve() / folder_name

    articles_dir = out_dir / "articles"
    github_dir = out_dir / "github"
    videos_dir = out_dir / "videos"
    for d in (out_dir, articles_dir, github_dir, videos_dir):
        d.mkdir(parents=True, exist_ok=True)

    # 1. results.json
    (out_dir / "results.json").write_text(
        json.dumps(
            {
                "query": query,
                "target_lang": target_lang,
                "expanded_queries": expanded_queries,
                "summary": summary,
                "count": len(results),
                "results": [r.model_dump() for r in results],
            },
            ensure_ascii=False,
            indent=2,
        ),
        encoding="utf-8",
    )

    # 2. Per-item organized notes, shortcuts & clone commands
    clone_lines: list[str] = ["#!/usr/bin/env bash", "set -e", ""]
    videos_to_download: list[CrawlResult] = []

    for idx, r in enumerate(results, start=1):
        fname = f"{idx:02d}_{r.original_lang}_{_safe_slug(r.translated_title, 36)}"
        highlights_md = "\n".join(f"- {h}" for h in (r.highlights or []))
        note_md = (
            f"# {r.translated_title}\n\n"
            f"- **Source:** {r.source} (`{r.original_lang} → {r.target_lang.upper()}`)\n"
            f"- **URL:** {r.url}\n"
            f"- **Meta:** {r.meta}\n\n"
            f"## Summary\n\n{r.translated_snippet}\n\n"
        )
        if highlights_md:
            note_md += f"## Highlights\n\n{highlights_md}\n\n"
        if r.original_title != r.translated_title or r.original_snippet != r.translated_snippet:
            note_md += f"## Original ({r.original_lang})\n\n**{r.original_title}**\n\n{r.original_snippet}\n\n"

        page_text = (r.extra or {}).get("page_text")
        if page_text:
            note_md += f"## Full text\n\n{page_text}\n\n"

        if r.type == "github":
            code = (r.extra or {}).get("code", "")
            if code:
                note_md += f"## Clone / Install\n\n```bash\n{code}\n```\n"
                if code.startswith("git clone "):
                    clone_lines.append(code)
            (github_dir / f"{fname}.md").write_text(note_md, encoding="utf-8")
            _write_webloc(github_dir / f"{fname}.webloc", r.url)

        elif r.type == "video":
            timestamps = (r.extra or {}).get("timestamps") or []
            if timestamps:
                note_md += "## Timestamps\n\n" + "\n".join(f"- {ts}" for ts in timestamps) + "\n"
            (videos_dir / f"{fname}.md").write_text(note_md, encoding="utf-8")
            _write_webloc(videos_dir / f"{fname}.webloc", r.url)
            if download_videos and len(videos_to_download) < max_video_downloads:
                videos_to_download.append(r)

        else:
            (articles_dir / f"{fname}.md").write_text(note_md, encoding="utf-8")
            _write_webloc(articles_dir / f"{fname}.webloc", r.url)

    if len(clone_lines) > 3:
        clone_script = github_dir / "clone_all.sh"
        clone_script.write_text("\n".join(clone_lines) + "\n", encoding="utf-8")
        clone_script.chmod(0o755)

    # 3. Optional real MP4 downloads via yt-dlp (bounded size + timeout)
    failures: list[dict[str, str]] = []
    total = len(videos_to_download)
    fractions = [0.0] * total
    finished = 0
    max_bytes = (shutil.disk_usage(videos_dir).free - KEEP_FREE_BYTES) // max(1, total)

    async def _report(index: int, fraction: float) -> None:
        fractions[index] = fraction
        if on_video:
            await on_video(finished, total, sum(fractions) / total)

    async def _download(index: int, r: CrawlResult) -> None:
        nonlocal finished
        reason = await _download_video_mp4(r.url, videos_dir, max_bytes, lambda f: _report(index, f))
        if reason:
            label = VIDEO_FAILURES[reason][0 if target_lang == "ru" else 1]
            failures.append({"title": r.translated_title, "url": r.url, "reason": label})
        finished += 1
        await _report(index, 1.0)

    if total:
        if on_video:
            await on_video(0, total, 0.0)
        await asyncio.gather(*(_download(i, r) for i, r in enumerate(videos_to_download)))
        for leftover in videos_dir.glob("*.part"):
            leftover.unlink(missing_ok=True)
    downloaded_count = total - len(failures)

    # 4. Top-level SUMMARY.md
    lines = [
        f"# 🕷️ AliSpi Research: {query}",
        "",
        f"- **Date:** {datetime.now().strftime('%Y-%m-%d %H:%M')}",
        f"- **Results:** {len(results)}",
        f"- **Videos downloaded (MP4):** {downloaded_count}",
        *(f"- **Not downloaded ({f['reason']}):** [{f['title']}]({f['url']})" for f in failures),
        "",
        "## Cross-Lingual Summary",
        "",
        summary,
        "",
        "## Expanded Multilingual Queries",
        "",
    ]
    for code, qtext in expanded_queries.items():
        lines.append(f"- **{code}:** `{qtext}`")
    lines.append("")
    lines.append("## Captured Sources")
    lines.append("")
    for idx, r in enumerate(results, start=1):
        lines.append(f"{idx}. **[{r.type.upper()} | {r.original_lang}]** [{r.translated_title}]({r.url}) — *{r.source}* ({r.meta})")
        if r.translated_snippet:
            lines.append(f"   > {r.translated_snippet[:240]}")
    (out_dir / "SUMMARY.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    return {
        "export_path": str(out_dir),
        "files_saved": len(results),
        "videos_downloaded": downloaded_count,
        "video_failures": failures,
    }
