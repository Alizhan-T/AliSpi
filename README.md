<div align="center">

# 🕷️ AliSpi

**Multilingual Deep Research Spider Crawler for macOS**

[![Release](https://img.shields.io/github/v/release/Alizhan-T/AliSpi?color=e6264a&label=Release)](https://github.com/Alizhan-T/AliSpi/releases)
[![Platform](https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-11131a?logo=apple&logoColor=white)](https://github.com/Alizhan-T/AliSpi/releases)
[![Stack](https://img.shields.io/badge/Stack-SwiftUI%20%2B%20FastAPI-1f6feb)](#architecture)
[![Zero-Key](https://img.shields.io/badge/Zero--Key%20Mode-Free%20Out%20of%20the%20Box-30d158)](#configuration--byok)
[![License](https://img.shields.io/badge/License-MIT-6e7681)](LICENSE)

<p>
  <b>English</b> · <a href="README.ru.md">Русский</a>
</p>

<p>
  <a href="#preview">Preview</a> •
  <a href="#download--install">Download</a> •
  <a href="#features">Features</a> •
  <a href="#browser-mode">Browser Mode</a> •
  <a href="#export-pack">Export Pack</a> •
  <a href="#architecture">Architecture</a> •
  <a href="#quick-start-from-source">Build from Source</a> •
  <a href="#local-api">API</a> •
  <a href="#safety--privacy">Safety</a>
</p>

</div>

---

**AliSpi** is an open-source local research client for macOS (`SwiftUI` + `AppKit` + async `FastAPI` backend). Enter any query and an articulated matte-black **8-legged IK spider** (or a **Swarm ×3**) hunts across the multilingual web, grows a live **Knowledge Graph**, highlights key passages in a **Live Reader**, translates findings into **Russian or English**, and saves a folder with a **one-page report**, full texts, PDFs and **up to 720p MP4 videos**.

Works **100% free out of the box (Zero-Key Mode)** with zero sign-up required — and optionally upgrades with your own keys (**BYOK**: Gemini, OpenAI, OpenRouter, Ollama, GitHub Token, SearXNG, Tavily).

---

## Preview

<div align="center">
  <img src="docs/media/demo.gif" alt="AliSpi demo: launch, reading pages in the Hunt view, and the graph" width="900" />
  <br />
  <sub>
    The spider reads real pages: its feet stand on words, and red threads lead to words from the query, then every find joins the graph ·
    <a href="docs/media/demo.mp4">Watch HD MP4 (24fps, 1240px)</a>
  </sub>
</div>

<br />

| Hunt: the spider reads real pages | The report every search ends with |
| :---: | :---: |
| <img src="docs/media/hunt.png" alt="The spider drags a passage of a page about black holes to the map of topics" width="460" /> | <img src="docs/media/report.png" alt="Report page: main points with sources" width="460" /> |
| **Knowledge Graph & Live Reader** | **Options** |
| <img src="docs/media/graph-and-reader.png" alt="Knowledge Graph and Live Reader" width="460" /> | <img src="docs/media/options-popover.png" alt="Options panel" width="460" /> |

---

## Download & Install

1. Download **`AliSpi-v*-macOS-arm64.dmg`** (and optional `SHA256SUMS.txt`) from the [**latest release**](https://github.com/Alizhan-T/AliSpi/releases/latest).
2. Drag **`AliSpi.app`** into **Applications** and open it.
3. Because the build is not notarized by Apple, macOS will block the first launch — allow it via:
   **System Settings → Privacy & Security → Open Anyway**.

> **Standalone bundle:** Python 3.12, `ffmpeg`, `yt-dlp`, `curl_cffi`, and the FastAPI backend are packaged inside `AliSpi.app`. No Homebrew, Python, or Terminal setup is required (Apple Silicon, macOS 14+).  
> Full release history: [CHANGELOG.md](CHANGELOG.md).

---

## Features

### Native macOS Workspace & Spider Engine
- **Hunt view:** found pages open live inside the window. The spider weaves a net around a matching passage, tears it off and drags it to the map. The built-in browser keeps no cookies or history.
- **Map of the finds:** topics grow while the spider reads. Click one to see its pages, send the spider there with **Dig here** or drop it with **Not this**. **Already clear** shows the main points with their sources.
- **Deep hunt:** goes on by links from page to page, obeys robots.txt and stops by itself when new pages only repeat what is found. **Enough** ends the search at once with a report.
- **Report inside the app:** a link opens the site at the very passage, one button leads back to the same line, another saves the PDF.
- **Native macOS Window (`Hunt | Graph | List | Report | Mini`):** Standard resizable macOS window with close, minimize, and full-screen controls, remembered window geometry, and Dock reopen. Closing the window keeps AliSpi in the Dock.
- **Silk Tension Launch Intro:** Native startup animation where the spider sprints across silver silk strands before unveiling the workspace, at up to 120fps on ProMotion displays (click to skip).
- **Desktop spider:** Click-through (`ignoresMouseEvents = true`) spider(s) drawn with thin lines and three-part legs, in seven colours, crawling across real desktop windows with speed control (`1× / 2× / 4×`), **1 Spider / Swarm ×3**, cursor-following while idle, and continuous active roaming until every result and video finishes.
- **Knowledge Graph + Live Reader:**
  - **Left pane (`KnowledgeGraphView`):** Real-time constellation graph connecting `Query → Active Languages → Wave 1 / Wave 2 Sources` with live activity telemetry.
  - **Right pane (`LiveReaderView`):** Streams captured text from READMEs, transcripts, forums, and papers while a mini-spider snaps highlights onto key sentences.
- **Ask Results:** Ask follow-up questions in the bottom bar grounded directly in the captured session, with clickable `[1]`, `[2]` source citations.

### Smart Search, Topic Routing & Downloads
- **Query-Aware Languages:** Searches in your query's language plus English by default (`Mine`), with one-click expansion to **6** (`EN, ZH, JA, DE, KO, RU`) or **10 languages** (`+ FR, ES, PT, IT`).
- **Automatic Topic Routing:**
  - **Everyday & news queries** (e.g., crypto forecasts, recipes, guides) stick to ordinary web sources, Wikipedia, forums, and videos — keeping GitHub, Stack Overflow, Hacker News, and Habr out of the way.
  - **Study / article queries** (*"статьи про фотосинтез"*, essays, coursework) put **OpenAlex** and **arXiv** research papers first.
  - **Video queries** (*"видео про котиков"*) prioritize videos in your query's language first.
  - **Developer / engineering queries** automatically bring in GitHub, Hugging Face, Stack Overflow, Hacker News, Habr, Qiita, and Dev.to.
  - Manually toggling source pills always respects your exact selection.
- **Deep Research (`2 Waves`):** Wave 1 summarizes initial findings, plans a targeted follow-up query, and automatically launches Wave 2.
- **Flexible MP4 Video Downloads (1–20):** Choose how many videos to download directly in **Options**. AliSpi fetches up to **720p H.264 + AAC** (QuickTime-ready, no artificial length cap), automatically replaces failed/blocked links from a backup queue, skips live broadcasts and tiny hover previews, cleans temporary `.part` files, and always leaves at least **2 GB** of free disk space.

---

## Supported Sources

| Category | Built-in Free Connectors | Optional Enhancers |
|---|---|---|
| **GitHub / AI** | GitHub Search API (ranked by relevance + `README.md`), Hugging Face Hub | `GITHUB_TOKEN` (30 req/min) |
| **Videos** | YouTube (captions & timestamps), Bilibili (`ZH`), VK Video, Dailymotion, Dzen, HTML5/yt-dlp sites | Browser Mode YouTube |
| **Forums** | Reddit, Stack Overflow, Hacker News | — |
| **Papers** | OpenAlex (250M+ works), arXiv | — |
| **Articles** | Multi-region DuckDuckGo, Wikipedia (10 langs), Qiita (`JA`), Habr (`RU`), Dev.to | Local **SearXNG** (70+ engines), **Tavily** |

---

## Browser Mode

Enabled by default in **Options** (`Search in my browsers`). AliSpi opens your installed Chromium-based browsers in visible windows using a **separate isolated profile** — your personal tabs, cookies, history, and passwords are never touched.

| Search Engine | Preferred Browser |
|---|---|
| Google, YouTube | Google Chrome |
| Yandex | Yandex Browser |
| Bing | Microsoft Edge |
| DuckDuckGo | Brave, Opera, or Vivaldi |

If a preferred browser is not installed, AliSpi falls back to another available Chromium browser. *Safari and Firefox are not supported.*

- **Focused & Readable:** Saves **3, 6, or 10 pages** (up to 8,000 characters of extracted text per page) plus **1–20 MP4 videos** per search.
- **Stays Out of Your Way:** Automatically shrinks to floating **Mini mode** while browsers are open, shows stage & download percentages, and expands back to the full window with a **"Done"** summary card once finished.
- **Human-in-the-Loop CAPTCHAs:** CAPTCHAs and anti-bot checks are **never bypassed**. If an engine asks for verification, AliSpi shows a yellow countdown banner and pauses up to **90 seconds** for you to solve it in the browser window, or cleanly skips that engine.

---

## Export Pack

Every search automatically exports a clean folder named after your query (default: `~/Desktop/AliSpi/<query>/`, configurable via `ALISPI_EXPORT_DIR`):

```text
~/Desktop/AliSpi/articles about photosynthesis/
├── Open me.html            # The report: main points with sources, projects, papers, videos. Works offline
├── Projects/<name>/        # The project's description and its code as an archive (AliSpi never runs it)
├── Articles/               # Full texts of articles
├── Papers/                 # Open-access PDFs, References.txt (APA) and references.bib
├── Discussions/            # Texts of discussions
├── Videos/                 # Downloaded MP4s
└── Data/                   # results.json, Report.md and the report's images
```

A folder appears only when there is something to put in it.

---

## Menu Bar & Shortcuts

| Shortcut | Action |
|---|---|
| `⌘K` | Show / hide AliSpi main window |
| `⌘O` | Toggle desktop spider overlay on / off |
| `⌘R` | Cancel active crawl and recall spider to portal |
| `⌘Q` | Quit AliSpi (also cleanly stops the local backend) |

The shortcuts work while AliSpi is the active app. The same actions are always available from the spider icon in the menu bar.

All runtime options live inside the top-right **Options** popover (`slider.horizontal.3`): interface language (`Русский / English`), Browser Mode (`3 / 6 / 10` pages), search language scope (`Mine / 6 / 10`), Deep Research (`2 waves`), Swarm `×3`, spider speed (`1× / 2× / 4×`), cursor following, auto-save & MP4 download stepper (`1–20`), and age-gated **Adult content (18+)**.

---

## Architecture

```text
┌─────────────────────────────────────────────────────────────────────────┐
│  macOS Native App (SwiftUI + AppKit, macOS 14+)                         │
│  • Standard Window: Spotlight Search, Knowledge Graph, Live Reader, Ask │
│  • Silk Tension Launch Intro (Canvas)                                   │
│  • Click-Through Full-Screen IK Spider Overlay                          │
│  • BackendLauncher: manages bundled Python 3.12 + Keychain API keys     │
└──────────────────────────────────▲──────────────────────────────────────┘
                                   │ Localhost-only WebSocket & REST
                                   │ ws://127.0.0.1:8765/ws/crawl
                                   ▼
┌─────────────────────────────────────────────────────────────────────────┐
│  Python Async Backend (FastAPI + httpx + asyncio + Playwright + yt-dlp) │
│  1. Two-Layer Safety Guard + Topic Classifier + Query Translation       │
│  2. Parallel Multi-Source Discovery (Normal Mode or Browser Mode)       │
│  3. Relevance Filtering, Deep Page Extraction & Highlight Snapping      │
│  4. Optional Wave-2 Deep Research, Synthesis & Session Q&A (/api/ask)   │
│  5. Report and folder: full texts, PDFs, code, up to 720p MP4 via yt-dlp│
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Quick Start (From Source)

Requires **macOS 14+** (Apple Silicon), Xcode Command Line Tools (`swift`), and Python 3.11+.

### Run in Development Mode

```bash
git clone https://github.com/Alizhan-T/AliSpi.git
cd AliSpi
chmod +x run.sh
./run.sh
```

`run.sh` creates `backend/.venv`, installs dependencies, starts FastAPI on `127.0.0.1:8765`, compiles the SwiftUI app, and launches **AliSpi**.

### Build Standalone `AliSpi.app` & `.dmg`

```bash
./scripts/build_app.sh
```

Compiles a release Swift binary, generates the custom `.icns` icon, bundles standalone Python 3.12 + backend dependencies into `dist/AliSpi.app`, packages `dist/AliSpi-v<version>-macOS-arm64.dmg`, and installs directly into `/Applications/AliSpi.app`.

### Optional: Local SearXNG (70+ Engines)

```bash
./scripts/start_searxng.sh
# Add SEARXNG_URL=http://127.0.0.1:8080 to .env or AliSpi Settings
```

### Run Backend Tests

```bash
cd backend
.venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest -v
```

---

## Configuration & BYOK

Copy `.env.example` to `.env` or enter keys directly in **AliSpi Settings** (key icon in the toolbar — stored securely in the **macOS Keychain**):

```bash
cp .env.example .env
```

| Variable | Default | Description |
|---|---|---|
| `ALISPI_HOST` / `ALISPI_PORT` | `127.0.0.1` / `8765` | Local backend bind address and port |
| `ALISPI_EXPORT_DIR` | `~/Desktop/AliSpi` | Destination directory for exported research folders |
| `MAX_VIDEO_DOWNLOADS` | `3` | Default video download count (`1–20`) when not overridden by client |
| `SAFE_SEARCH` | `strict` | SafeSearch level (`strict` \| `moderate` \| `off`) |
| `BLOCKED_DOMAINS` | *(empty)* | Extra comma-separated domains to exclude |
| `GEMINI_API_KEY` / `GEMINI_MODEL` | `gemini-3.5-flash-lite` | Optional Google Gemini LLM for synthesis & Q&A |
| `OPENAI_API_KEY` / `OPENAI_BASE_URL` / `OPENAI_MODEL` | `gpt-4o-mini` | Optional OpenAI, OpenRouter, Groq, or DeepSeek endpoint |
| `OLLAMA_URL` / `OLLAMA_MODEL` | `http://127.0.0.1:11434` | Optional 100% offline local Ollama model |
| `GITHUB_TOKEN` | *(empty)* | Raises GitHub Search API rate limit (30 req/min) |
| `SEARXNG_URL` / `TAVILY_API_KEY` | *(empty)* | Optional self-hosted SearXNG or Tavily connectors |

---

## Local API

The backend binds strictly to localhost (`127.0.0.1:8765`) and rejects foreign browser `Origin` / `Host` headers. Interactive Swagger docs are available at `http://127.0.0.1:8765/docs`.

| Endpoint | Description |
|---|---|
| `GET /health` | Server health, version, and active LLM provider |
| `GET /config` / `POST /config` | Read sanitized config status or persist BYOK keys to macOS Keychain |
| `POST /api/crawl` | Run a synchronous crawl and export results to disk |
| `POST /api/ask` | Ask a follow-up question against a recent crawl session |
| `WS /ws/crawl` | Real-time streaming crawl events (`portal_open`, `node_discovered`, `node_reading`, `progress`, `crawl_complete`, `ask`, `cancel`) |

Example headless crawl:

```bash
curl -X POST http://127.0.0.1:8765/api/crawl \
  -H "Content-Type: application/json" \
  -d '{"query": "photosynthesis research", "max_videos": 1, "browser_mode": false}'
```

---

## Safety & Privacy

- **Two-Layer Content Safety (`backend/alispi/safety.py`):**
  1. **Always-on hard blocks (non-bypassable):** Blocks CSAM and any adult query/result referencing minors, non-consensual intimate leaks / doxxing, weapons/explosives/illegal drug manufacturing, self-harm instructions, cybercrime tools, carding, and darknet (`.onion` / `.i2p`).
  2. **Configurable SafeSearch (strict by default):** Adult content (18+) is off by default and can only be unlocked after explicit age confirmation in **Options** (or `SAFE_SEARCH=off`), applying solely to queries that explicitly request adult material. After that confirmation AliSpi also answers a plain "Are you 18?" on sites; checks by document, face or card are never passed.
- **Local-First Security:** There is no AliSpi cloud server. The backend runs locally on `127.0.0.1`, rejects cross-origin web requests, and stores user-supplied API keys in the **macOS Keychain**. Queries are sent only to the external search engines, websites, translation endpoints, and optional BYOK LLM provider you choose.
- **Troubleshooting:** Backend logs are written to `~/Library/Logs/AliSpi/backend.log`.

### Disclaimer

AliSpi is an open-source local research client provided **"AS IS"** under the MIT License without warranty of any kind. The author does **not** host, store, mirror, or control any third-party websites, videos, repositories, or external search results displayed by the application. Users are solely responsible for how they use this software and for complying with applicable laws and third-party Terms of Service. Please report security issues via [SECURITY.md](SECURITY.md).

---

## License

MIT — see [LICENSE](LICENSE).
