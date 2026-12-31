"""Saves a finished search as a folder: one page to open, project facts and code, PDFs, full texts and MP4 videos."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import shutil
import signal
import sys
import time
import urllib.parse
from collections.abc import Awaitable, Callable
from datetime import datetime
from pathlib import Path
from typing import Any

from . import report
from .enrich import project_state
from .models import CrawlResult, TargetLang

log = logging.getLogger("uvicorn.error")


def _clean_folder_name(query: str, max_len: int = 48) -> str:
    """Human-readable macOS folder name (spaces kept, illegal path characters removed)."""
    cleaned = re.sub(r'[\\/:*?"<>|\r\n\t]+', " ", (query or "").strip())
    cleaned = re.sub(r"\s+", " ", cleaned).strip(" .")
    if len(cleaned) > max_len:
        cleaned = cleaned[:max_len].rsplit(" ", 1)[0].strip(" .") or cleaned[:max_len].strip(" .")
    return cleaned or "Поиск"


def _unique_folder(base_dir: Path, name: str) -> Path:
    root = base_dir.expanduser().resolve()
    candidate = root / name
    if not candidate.exists():
        return candidate
    idx = 2
    while (root / f"{name} ({idx})").exists():
        idx += 1
    return root / f"{name} ({idx})"


FOLDERS = {
    "ru": {
        "github": "Проекты", "paper": "Наука", "article": "Статьи", "video": "Видео", "forum": "Обсуждения",
        "data": "Данные", "page": "Открой меня.html", "about": "Описание.md", "notes": "Отчёт.md", "references": "Литература.txt",
    },
    "en": {
        "github": "Projects", "paper": "Papers", "article": "Articles", "video": "Videos", "forum": "Discussions",
        "data": "Data", "page": "Open me.html", "about": "About.md", "notes": "Report.md", "references": "References.txt",
    },
}


def _file_names(results: list[CrawlResult], taken: set[str]) -> dict[str, str]:
    """A readable file name for every result; finds with the same title are told apart by a number."""
    names: dict[str, str] = {}
    for r in results:
        title = r.original_title.split("/")[-1] if r.type == "github" else r.translated_title
        base = _clean_folder_name(re.sub(r"[#%\[\]{}^|`]+", " ", title), 70)
        name, number = base, 2
        while name.lower() in taken:
            name, number = f"{base} ({number})", number + 1
        taken.add(name.lower())
        names[r.id] = name
    return names


START_SECONDS = 90  # to open the page and find the stream
FIRST_BYTES_SECONDS = 60  # the stream is known, but nothing comes
STALL_SECONDS = 300  # silence during a download, e.g. while a long video is being merged
MAX_PARALLEL_DOWNLOADS = 4
MAX_SHOWN_FAILURES = 4
GIVE_UP_SECONDS = 600  # stop trying other sites when nothing has worked for this long
QUICK_FAILURE_SECONDS = 12
KEEP_FREE_BYTES = 2 * 1024**3  # never fill the disk completely
PROGRESS_PREFIX = "ALISPI_PROGRESS"
STARTED_MARK = "ALISPI_STARTED"

VIDEO_FAILURES = {
    "no_space": ("не хватает места на диске", "not enough disk space"),
    "live": ("прямой эфир или превью", "live broadcast or short preview"),
    "timeout": ("скачивание зависло", "download stalled"),
    "protected": ("защищено от скачивания", "DRM-protected"),
    "limited": ("YouTube временно ограничил загрузки, попробуй позже", "YouTube is limiting downloads for now, try later"),
    "login": ("нужен вход на сайт", "login required"),
    "unsupported": ("сайт не поддерживается", "site not supported"),
    "unreachable": ("сайт не открывается из этой сети", "the site cannot be reached from this network"),
    "forbidden": ("сайт отказал в доступе", "the site refused access"),
    "country": ("недоступно в твоей стране", "not available in your country"),
    "gone": ("видео удалено или скрыто", "the video was removed or hidden"),
    "changed": ("загрузчик не смог разобрать страницу сайта", "the downloader could not read the site's page"),
    "error": ("ошибка сайта или сети", "site or network error"),
}
# After this many such failures the site's other videos are skipped; the last three may concern a single video
_FAILURES_BEFORE_SKIP = {"limited": 1, "unreachable": 1, "forbidden": 2, "country": 2, "login": 2, "error": 3, "changed": 3}
_RETRY_AS_BROWSER = frozenset({"error", "forbidden", "changed", "unreachable"})
_UNREACHABLE_RE = re.compile(
    r"timed out|timeout|connection (?:reset|refused|aborted|closed)|failed to resolve|resolve host|name or service|nodename nor|"
    r"network is unreachable|no route to host|certificate|\bssl|\btls|curl: \((?:6|7|28|35|56|60)\)|http error 451"
)


# Unfinished files, and separate streams that yt-dlp names "Title [id].f137.mp4" before merging
_LEFTOVER_RE = re.compile(r"\.(?:part|ytdl)$|\.part-Frag\d+$|\]\.f\d[\w-]*\.\w{2,4}$")
_DIRECT_MEDIA_URL_RE = re.compile(r"\.(?:mp4|m3u8|webm)(?:[?#].*)?$", re.I)


def _classify_failure(stderr: str) -> str:
    low = stderr.lower()
    if "drm" in low:
        return "protected"
    if "not a bot" in low or "player response" in low:  # YouTube asks this when one address has downloaded a lot
        return "limited"
    if any(mark in low for mark in ("sign in", "log in", "login", "private video", "cookies", "members-only")):
        return "login"
    if "unsupported url" in low:
        return "unsupported"
    if re.search(r"(?:your|this) (?:country|location|region)|geo.?restrict", low):
        return "country"
    if _UNREACHABLE_RE.search(low):
        return "unreachable"
    if "http error 403" in low:
        return "forbidden"
    if re.search(r"http error 4(?:04|10)|\b(?:removed|deleted|no longer available|unavailable|disabled)\b", low):
        return "gone"
    if re.search(r"unable to extract|no video formats|failed to parse", low):
        return "changed"
    return "error"


def site_of(url: str) -> str:
    """rt.example.com and www.example.com are the same site."""
    host = (urllib.parse.urlparse(url).hostname or "").lower()
    return "youtube.com" if host == "youtu.be" else ".".join(host.split(".")[-2:])


def _shown_failures(failures: list[dict[str, str]]) -> list[dict[str, str]]:
    """One line per site and reason, so that a long search does not end in a wall of text."""
    groups: dict[tuple[str, str], list[dict[str, str]]] = {}
    for failure in failures:
        groups.setdefault((site_of(failure["url"]), failure["reason"]), []).append(failure)
    lines = [same[0] if len(same) == 1 else {**same[0], "title": site} for (site, _), same in groups.items()]
    return lines[:MAX_SHOWN_FAILURES]


async def _kill_with_helpers(proc: asyncio.subprocess.Process) -> None:
    """yt-dlp leads its own process group, so ffmpeg stops together with it."""
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        proc.kill()
    await proc.wait()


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


async def _run_ytdlp_once(
    url: str,
    target_dir: Path,
    max_bytes: int,
    on_fraction: Callable[[float], Awaitable[None]] | None = None,
    referer: str = "",
    impersonate: bool = False,
    title: str = "",
    saved_files: list[Path] | None = None,
) -> str | None:
    ffmpeg = _find_ffmpeg()
    node = _find_node()
    # Direct .mp4/.m3u8 URLs often have numeric filenames (e.g. 49378.mp4): the page title is used for those,
    # and the title from the search elsewhere: many sites put hashtags where the name should be
    if title:
        safe_title = _clean_folder_name(title, 60).replace("%", "%%")
        out_template = str(target_dir / f"{safe_title} [%(id)s].%(ext)s")
    else:
        out_template = str(target_dir / "%(title).60s [%(id)s].%(ext)s")
    cmd = [
        sys.executable,
        "-m",
        "yt_dlp",
        *(["--ffmpeg-location", ffmpeg] if ffmpeg else []),
        *(["--js-runtimes", f"node:{node}"] if node else []),
        *(["--referer", referer] if referer else []),
        *(["--impersonate", "chrome"] if impersonate else []),
        "--socket-timeout",
        "15",
        "--retries",
        "3",
        "--fragment-retries",
        "10",
        "--extractor-retries",
        "1",
        "--concurrent-fragments",
        "6",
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
        "!is_live & duration>=?25",  # skip live streams and <25s previews; ? allows unknown duration on direct MP4s
        "--max-filesize",
        str(max_bytes),
        "-f",
        _video_format(can_merge=ffmpeg is not None),
        "--merge-output-format",
        "mp4",
        "-o",
        out_template,
        url,
    ]
    saved = ""
    started = flowing = False
    errors: list[str] = []
    best = 0.0
    try:
        env = {**os.environ, "PATH": _tool_path()}
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            env=env,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.STDOUT,
            start_new_session=True,
        )
        assert proc.stdout
        last_report = 0.0
        try:
            while raw := await asyncio.wait_for(proc.stdout.readline(), timeout=STALL_SECONDS if flowing else FIRST_BYTES_SECONDS if started else START_SECONDS):
                line = raw.decode(errors="ignore").strip()
                if line.startswith(PROGRESS_PREFIX):
                    flowing = flowing or line.split()[1:2] not in ([], ["NA"], ["0"])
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
            return "timeout" if flowing else "unreachable"
        finally:
            if proc.returncode is None:  # stalled or the crawl was cancelled
                await _kill_with_helpers(proc)
        if saved and Path(saved).exists():
            if saved_files is not None:
                saved_files.append(Path(saved))
            return None
        if proc.returncode == 0:
            # yt-dlp exits with 0 both when --match-filters rejects a video and when --max-filesize does
            return "no_space" if started else "live"
        reason = _classify_failure("\n".join(errors))
        host = urllib.parse.urlparse(url).hostname
        log.warning("Video from %s not downloaded (%s): %s", host, reason, " | ".join(errors)[-400:] or f"exit code {proc.returncode}")
        return reason
    except Exception:
        return "error"


async def _download_video_mp4(
    url: str,
    target_dir: Path,
    max_bytes: int,
    on_fraction: Callable[[float], Awaitable[None]] | None = None,
    referer: str = "",
    title: str = "",
    saved_files: list[Path] | None = None,
) -> str | None:
    """Download one video via yt-dlp, retrying once the way a browser connects if the site did not answer properly."""
    if max_bytes <= 0:
        return "no_space"
    began = time.monotonic()
    reason = await _run_ytdlp_once(
        url, target_dir, max_bytes, on_fraction, referer=referer, impersonate=False, title=title, saved_files=saved_files
    )
    if reason == "unreachable" and time.monotonic() - began > QUICK_FAILURE_SECONDS:
        return reason  # the site is silent, so waiting for it again is pointless
    if reason in _RETRY_AS_BROWSER:
        reason = await _run_ytdlp_once(
            url, target_dir, max_bytes, on_fraction, referer=referer, impersonate=True, title=title, saved_files=saved_files
        )
    return reason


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
    more_videos: Callable[[int, set[str]], Awaitable[list[CrawlResult]]] | None = None,
    enrich: Callable[[list[CrawlResult], dict[str, str], dict[str, Path]], Awaitable[None]] | None = None,
    recount: Callable[[], str] | None = None,
    summary_is_prose: bool = False,
    enough: asyncio.Event | None = None,
) -> dict[str, Any]:
    """Create a folder with the report page, texts, code, PDFs and optional MP4s.

    enrich(results, file names, folders) completes the finds from the network before they are written.

    more_videos(missing, sites that failed) is asked for replacements while videos are still missing; they join `results`,
    and recount() then gives the summary that includes them. Once `enough` is set, no more videos are waited for.
    """
    out_dir = _unique_folder(base_dir, _clean_folder_name(query))

    names_of = FOLDERS[target_lang]
    folders = {kind: out_dir / names_of[kind] for kind in ("github", "paper", "article", "video", "forum", "data")}
    folders["images"] = folders["data"] / "images"
    videos_dir = folders["video"]
    folders["data"].mkdir(parents=True, exist_ok=True)
    taken: set[str] = set()
    files = _file_names(results, taken)
    if enrich:
        await enrich(results, files, folders)

    # 1. results.json
    def _write_json() -> None:
        (folders["data"] / "results.json").write_text(
            json.dumps(
                {
                    "query": query,
                    "target_lang": target_lang,
                    "expanded_queries": expanded_queries,
                    "summary": summary,
                    "count": len(results),
                    "results": [{**r.model_dump(), "extra": {k: v for k, v in r.extra.items() if k != "readme"}} for r in results],
                },
                ensure_ascii=False,
                indent=2,
                default=lambda path: os.path.relpath(path, out_dir) if isinstance(path, Path) else str(path),
            ),
            encoding="utf-8",
        )

    _write_json()

    # 2. Texts worth keeping: full articles, project descriptions, discussions
    notes: dict[str, Path] = {}
    videos_to_download = [r for r in results if r.type == "video"] if download_videos else []

    def _write_note(r: CrawlResult) -> None:
        if r.type in ("video", "paper"):
            return
        text = str(r.extra.get("readme") or r.extra.get("page_text") or "")
        if not text and r.type != "github":
            return  # the page already shows everything there is
        facts = [f"- {r.url}", *([f"- {r.meta}"] if r.meta else [])]
        if r.type == "github" and "pushed_at" in r.extra:
            facts.append(f"- {report.state_text(target_lang, project_state(r.extra))}")
        note = "\n".join([f"# {r.translated_title}", "", *facts, "", r.translated_snippet, ""])
        if r.original_snippet != r.translated_snippet:
            note += f"\n> {r.original_title}\n>\n> {r.original_snippet}\n"
        if text:
            note += f"\n---\n\n{text}\n"
        folder = folders[r.type] / files[r.id] if r.type == "github" else folders[r.type]
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / (names_of["about"] if r.type == "github" else f"{files[r.id]}.md")
        path.write_text(note, encoding="utf-8")
        notes[r.id] = path

    for result in results:
        _write_note(result)

    papers = [r for r in results if r.type == "paper"]
    if papers:
        folders["paper"].mkdir(parents=True, exist_ok=True)
        today = datetime.now().date()
        style = (lambda r: report.citations.gost(r, today)) if target_lang == "ru" else report.citations.apa
        entries = sorted((style(r) for r in papers), key=str.lower)
        (folders["paper"] / names_of["references"]).write_text(
            "\n".join(f"{i}. {entry}" for i, entry in enumerate(entries, start=1)) + "\n", encoding="utf-8"
        )
        (folders["paper"] / "references.bib").write_text("\n\n".join(report.citations.bibtex(r) for r in papers) + "\n", encoding="utf-8")

    # 3. Optional real MP4 downloads via yt-dlp (pulls backup candidates if earlier ones fail on blocked hosts)
    failures: list[dict[str, str]] = []
    goal = min(len(videos_to_download), max_video_downloads)
    if goal and more_videos:
        goal = max_video_downloads
    fractions: dict[int, float] = {}
    succeeded = 0
    best_progress = 0.0
    if goal:
        videos_dir.mkdir(parents=True, exist_ok=True)
    max_bytes = (shutil.disk_usage(out_dir).free - KEEP_FREE_BYTES) // max(1, goal)

    async def _report(index: int, fraction: float) -> None:
        nonlocal best_progress
        fractions[index] = fraction
        best_progress = max(best_progress, min(1.0, sum(fractions.values()) / goal))
        if on_video:
            await on_video(succeeded, goal, best_progress)

    waiting = list(enumerate(videos_to_download))
    sites_down: set[str] = set()
    strikes: dict[str, int] = {}
    last_success = time.monotonic()

    async def _download(index: int, r: CrawlResult) -> None:
        nonlocal succeeded, last_success
        extra_kwargs: dict[str, Any] = {}
        if referer := str((r.extra or {}).get("referer") or ""):
            extra_kwargs["referer"] = referer
        if r.translated_title:
            extra_kwargs["title"] = r.translated_title
        saved_files: list[Path] = []
        reason = await _download_video_mp4(
            r.url, videos_dir, max_bytes, lambda f: _report(index, f), saved_files=saved_files, **extra_kwargs
        )
        if saved_files:
            r.extra["video_file"] = saved_files[-1]
        if reason:
            label = VIDEO_FAILURES[reason][0 if target_lang == "ru" else 1]
            failures.append({"title": r.translated_title, "url": r.url, "reason": label})
            site = site_of(r.url)
            strikes[site] = strikes.get(site, 0) + 1
            if strikes[site] >= _FAILURES_BEFORE_SKIP.get(reason, 99):
                sites_down.add(site)
                waiting[:] = [item for item in waiting if site_of(item[1].url) not in sites_down]
            await _report(index, 0.0)  # a backup takes this place
        else:
            succeeded += 1
            last_success = time.monotonic()
            await _report(index, 1.0)

    if goal:
        if on_video:
            await on_video(0, goal, 0.0)
        running: set[asyncio.Task[None]] = set()
        stop = asyncio.create_task((enough or asyncio.Event()).wait())
        try:
            while not stop.done():
                # Never start more than are still missing, so the user gets exactly the number they chose
                while waiting and len(running) < min(MAX_PARALLEL_DOWNLOADS, goal - succeeded):
                    running.add(asyncio.create_task(_download(*waiting.pop(0))))
                missing = goal - succeeded - len(running)
                if missing > 0 and not waiting and more_videos and time.monotonic() - last_success < GIVE_UP_SECONDS:
                    asked = asyncio.create_task(more_videos(missing, sites_down))
                    await asyncio.wait({asked, stop}, return_when=asyncio.FIRST_COMPLETED)
                    if stop.done():
                        asked.cancel()
                        await asyncio.gather(asked, return_exceptions=True)
                        break
                    found = asked.result()
                    if not found:
                        more_videos = None
                    for result in found:
                        results.append(result)
                        files.update(_file_names([result], taken))
                        waiting.append((len(results) + len(videos_to_download), result))
                    continue
                if not running:
                    break
                done, _ = await asyncio.wait({*running, stop}, return_when=asyncio.FIRST_COMPLETED)
                running -= done
                for task in done - {stop}:
                    task.result()
        finally:
            for task in (stop, *running):
                task.cancel()
            await asyncio.gather(stop, *running, return_exceptions=True)
            for leftover in videos_dir.iterdir():
                if leftover.is_file() and _LEFTOVER_RE.search(leftover.name):
                    leftover.unlink(missing_ok=True)
        if on_video:
            await on_video(succeeded, goal, 1.0)
        extra_saved = [r for r in results if r.extra.get("video_file") and "image_file" not in r.extra]
        if enrich and extra_saved:
            await enrich(extra_saved, files, folders)  # covers for the videos found later
        if not any(videos_dir.iterdir()):
            videos_dir.rmdir()
    downloaded_count = succeeded
    if recount:
        summary = recount()
    _write_json()

    # Sites that were skipped without a download attempt because they do not answer at all
    skipped = sorted(sites_down - {site_of(f["url"]) for f in failures})
    silent = [{
        "title": f"ещё сайтов: {len(skipped)}" if target_lang == "ru" else f"{len(skipped)} more sites",
        "url": "",
        "reason": "не открываются из этой сети" if target_lang == "ru" else "cannot be reached from this network",
    }] if skipped else []

    shown = _shown_failures(failures) + silent if succeeded < goal and not (enough and enough.is_set()) else []
    page = out_dir / names_of["page"]
    page.write_text(
        report.build(report.Report(
            folder=out_dir,
            query=query,
            lang=target_lang,
            results=results,
            expanded=expanded_queries,
            summary=summary if summary_is_prose else "",
            failures=shown,
            notes=notes,
        )),
        encoding="utf-8",
    )

    # The same as plain Markdown, for note apps
    lines = [
        f"# 🕷️ AliSpi Research: {query}",
        "",
        f"- **Date:** {datetime.now().strftime('%Y-%m-%d %H:%M')}",
        f"- **Results:** {len(results)}",
        f"- **Videos downloaded (MP4):** {downloaded_count}",
        *(f"- **Not downloaded ({f['reason']}):** [{f['title']}]({f['url']})" for f in failures),
        *([f"- **{silent[0]['title']}, {silent[0]['reason']}:** {', '.join(skipped)}"] if silent else []),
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
    (folders["data"] / names_of["notes"]).write_text("\n".join(lines) + "\n", encoding="utf-8")

    return {
        "export_path": str(out_dir),
        "files_saved": len(results),
        "videos_downloaded": downloaded_count,
        # With enough backups a failed candidate is not a problem worth showing
        "video_failures": shown,
        "report_path": str(page),
    }
