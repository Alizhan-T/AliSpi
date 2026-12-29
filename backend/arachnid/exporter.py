"""Automatic research folder exporter: creates organized folders with Markdown notes, .webloc links, and optional MP4 videos."""

from __future__ import annotations

import asyncio
import json
import os
import re
import sys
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


async def _download_video_mp4(url: str, target_dir: Path, max_filesize_mb: int = 80) -> str | None:
    """Download a single video as MP4 via yt-dlp with strict size and time caps."""
    yt_dlp_bin = Path(sys.executable).parent / "yt-dlp"
    cmd = [
        str(yt_dlp_bin) if yt_dlp_bin.exists() else "yt-dlp",
        "--no-playlist",
        "--no-warnings",
        "--ignore-errors",
        "--max-filesize",
        f"{max_filesize_mb}M",
        "-f",
        "best[ext=mp4][height<=720]/bestvideo[height<=720]+bestaudio/best[height<=720]/best",
        "--merge-output-format",
        "mp4",
        "-o",
        str(target_dir / "%(title).60s [%(id)s].%(ext)s"),
        url,
    ]
    try:
        # Apps launched from Finder/Dock do not inherit Homebrew's PATH, where ffmpeg usually lives
        env = {**os.environ, "PATH": os.pathsep.join([os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin"])}
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            env=env,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            await asyncio.wait_for(proc.communicate(), timeout=180.0)
        except asyncio.TimeoutError:
            return None
        finally:
            if proc.returncode is None:  # timed out or the crawl was cancelled
                proc.kill()
        if proc.returncode == 0:
            return url
    except Exception:
        return None
    return None


async def export_crawl_to_folder(
    base_dir: Path,
    query: str,
    target_lang: TargetLang,
    expanded_queries: dict[str, str],
    summary: str,
    results: list[CrawlResult],
    download_videos: bool = True,
    max_video_downloads: int = 3,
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
    video_urls_to_download: list[str] = []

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
            if download_videos and len(video_urls_to_download) < max_video_downloads:
                video_urls_to_download.append(r.url)

        else:
            (articles_dir / f"{fname}.md").write_text(note_md, encoding="utf-8")
            _write_webloc(articles_dir / f"{fname}.webloc", r.url)

    if len(clone_lines) > 3:
        clone_script = github_dir / "clone_all.sh"
        clone_script.write_text("\n".join(clone_lines) + "\n", encoding="utf-8")
        clone_script.chmod(0o755)

    # 3. Optional real MP4 downloads via yt-dlp (bounded size + timeout)
    downloaded_count = 0
    if video_urls_to_download:
        dl_res = await asyncio.gather(
            *(_download_video_mp4(u, videos_dir) for u in video_urls_to_download),
            return_exceptions=True,
        )
        downloaded_count = sum(1 for item in dl_res if isinstance(item, str) and item)

    # 4. Top-level SUMMARY.md
    lines = [
        f"# 🕷️ Arachnid Research: {query}",
        "",
        f"- **Date:** {datetime.now().strftime('%Y-%m-%d %H:%M')}",
        f"- **Results:** {len(results)}",
        f"- **Videos downloaded (MP4):** {downloaded_count}",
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
    }
