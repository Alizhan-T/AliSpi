# 🕷️ AliSpi — Multilingual Deep Research Spider Crawler

An open-source **10-language global research crawler** with a **native macOS glass panel & desktop spider overlay** (`SwiftUI` + `AppKit`), where a slender matte-black **8-legged IK spider** with crimson eyes (or a **Swarm ×3**) literally crawls out of your floating search portal across your desktop windows, grows a live **Knowledge Graph**, and highlights real extracted lines from **GitHub, Hugging Face, YouTube, Bilibili, Reddit, Stack Overflow, Hacker News, arXiv, OpenAlex, Qiita, Habr, Dev.to, Wikipedia, and 70+ SearXNG engines** — translating everything into **Russian or English**.

Works **100% free out of the box (Zero-Key Mode)**, with optional **BYOK** support for **Gemini, OpenAI, OpenRouter, Ollama, GitHub Token, SearXNG, and Tavily**.

---

## Download

Get the latest `.dmg` from [**Releases**](https://github.com/Alizhan-T/AliSpi/releases) (Apple Silicon, macOS 14+), drag AliSpi to Applications and open it. The app is not notarized by Apple, so on first launch allow it in **System Settings → Privacy & Security → Open Anyway**. What changed: [CHANGELOG.md](CHANGELOG.md).

---

## Features

- **Shadow Recluse Spider Overlay:** Slender matte-black 8-legged IK spider(s) with crimson eyes crawling click-through (`ignoresMouseEvents = true`) across your real macOS windows, speed control (`1x / 2x / 4x`), cursor following while idle, and **1 Spider / Swarm ×3**.
- **Glass Panel Workspace (`Graph | List | Mini`):**
  - **Left Pane (`KnowledgeGraphView`):** Live constellation graph growing from `Query → Languages → Wave 1 & Wave 2 Sources` + live activity line.
  - **Right Pane (`LiveReaderView`):** Live document text reader where a mini spider crawls across real READMEs, transcripts, Reddit threads, and papers, snapping yellow highlights onto key extracted clauses.
- **12+ Open-Web Sources & 10 Languages (`EN, ZH, JA, KO, DE, RU, FR, ES, PT, IT`):**
  - **GitHub / AI:** GitHub Search API (+ `README.md`) & **Hugging Face Hub** models
  - **Videos:** **YouTube** multilingual search (+ real CC captions & timestamps) & **Bilibili** (ZH)
  - **Forums:** **Reddit** (SafeSearch), **Stack Overflow**, & **Hacker News**
  - **Papers:** **OpenAlex** (250M+ global works) & **arXiv**
  - **Articles:** Multi-region **DuckDuckGo** (`kp=1`), **Qiita** (JA), **Habr** (RU), **Dev.to**, **Wikipedia** (10 langs), plus optional **SearXNG (70+ engines)** & **Tavily**
- **Deep Research (`DEEP ×2`):** 2-wave multi-hop spider — Wave 1 analyzes discovered findings, plans a follow-up deep-dive query, and launches Wave 2 automatically.
- **Ask Results (`POST /api/ask` & HUD bottom bar):** Ask follow-up questions grounded in everything the spider just crawled, with clickable `[1]`, `[2]` source citations.

---

## Staying on Topic

- **Languages:** by default AliSpi searches in the language of your query plus English. Searching 6 or 10 languages is an option.
- **Fitting sources:** GitHub, Stack Overflow, Hacker News, Habr and research papers join in only for technical or scientific queries. Everyday topics get websites, Wikipedia, Reddit and videos, with your own language first. If you pick the sources yourself, your choice is used as is.
- **Study and video queries:** papers come first when you look for articles or coursework, videos when you ask for videos.
- **Adult content** is off by default and unlocked only by an age confirmation in Options, only for queries that explicitly ask for it. Anything involving minors or missing consent is always blocked.
- **Relevance:** results in other scripts and results that share too few words with the query are dropped, so a search may return fewer items than the limit.

---

## Browser Mode ("Search in my browsers")

On by default in the macOS app (Options popover). AliSpi opens the browsers installed on your Mac in visible windows and searches:

| Engine | Preferred browser |
|---|---|
| Google, YouTube | Google Chrome |
| Yandex | Yandex Browser |
| Bing | Microsoft Edge |
| DuckDuckGo | Brave, Opera or Vivaldi |

If a preferred browser is missing, its engine opens in another installed one. Safari and Firefox are not supported.

- **Small by design:** 3, 6 or 10 pages plus as many videos as you choose (1–20) per search, saved to `~/Desktop/AliSpi/` with the page text (up to 8,000 characters each).
- **Videos up to 720p, any length:** no size or time limit. Live broadcasts are skipped, and at least 2 GB of disk space is always kept free.
- **Separate profile:** your own tabs, cookies and passwords are not touched.
- **Visible progress:** the panel shows the current stage and percentage, then a "Done" card with what was saved, which engines returned nothing and why a video was not downloaded.
- **CAPTCHAs are never bypassed:** AliSpi waits up to 90 seconds for you to complete the check in the window (a yellow banner shows the countdown), then skips that engine.
- **Out of the way:** the panel shrinks to Mini mode while the browsers are open and comes back when they close.

---

## Architecture

```text
┌────────────────────────────────────────────────────────────────────┐
│  macOS Native App (SwiftUI + AppKit, macOS 14+)                    │
│  • Glass Panel: Knowledge Graph + Live Reader + Ask                │
│  • Full-Screen Transparent IK Spider Overlay (60–120fps)           │
└───────────────────────────────▲────────────────────────────────────┘
                                │ WebSocket (ws://127.0.0.1:8765/ws/crawl)
                                ▼
┌────────────────────────────────────────────────────────────────────┐
│  Python Async Backend (FastAPI + httpx + asyncio)                  │
│  1. Safety Guard + 6/10-Language Query Expansion                   │
│  2. Wave 1 Discovery (GitHub, HF, YouTube, Bilibili, Reddit, SO,   │
│     HN, OpenAlex, arXiv, DDG, Qiita, Habr, Dev.to, Wiki, SearXNG)  │
│  3. Deep Crawl + Live Highlight Extraction + Translation           │
│  4. Optional Wave 2 Deep Research + Cross-Lingual Synthesis + Ask  │
└────────────────────────────────────────────────────────────────────┘
```

---

## Quick Start (macOS 14+)

```bash
git clone https://github.com/Alizhan-T/AliSpi.git
cd AliSpi
chmod +x run.sh
./run.sh
```

`run.sh` automatically creates a Python `.venv`, installs backend dependencies, starts FastAPI on `127.0.0.1:8765`, compiles the SwiftUI macOS overlay, and launches **AliSpi**.

### Build Standalone `AliSpi.app` & `.dmg` (No Terminal Needed)

```bash
./scripts/build_app.sh
```

Builds a release macOS app bundle with custom icon (`dist/AliSpi.app`), creates `dist/AliSpi-v<version>-macOS-arm64.dmg`, and installs directly to `/Applications/AliSpi.app` — open it from Spotlight or Dock and it automatically manages its own local Python backend.

The app carries its own Python, `ffmpeg` and backend, so it also runs on a Mac without Homebrew or this repo (Apple Silicon, macOS 14+). It is not notarized by Apple: on first launch macOS will block it until you allow it in **System Settings → Privacy & Security → Open Anyway**. The backend log is in `~/Library/Logs/AliSpi/backend.log`.

### Optional: Unlock 70+ Global Search Engines with Local SearXNG

```bash
./scripts/start_searxng.sh
# Then set SEARXNG_URL=http://127.0.0.1:8080 in .env (or in AliSpi Settings)
```

### Run Backend Tests

```bash
cd backend
.venv/bin/pip install -r requirements-dev.txt
.venv/bin/python -m pytest -v
```

---

## Optional BYOK Configuration

Copy `.env.example` to `.env` (or open the gear icon inside the macOS HUD):

```bash
cp .env.example .env
```

Supported optional providers:
- `GEMINI_API_KEY` — Google Gemini (`gemini-2.5-flash`)
- `OPENAI_API_KEY` + `OPENAI_BASE_URL` — OpenAI, OpenRouter, Groq, DeepSeek, etc.
- `OLLAMA_MODEL` + `OLLAMA_URL` — 100% local offline LLM
- `GITHUB_TOKEN` — higher GitHub API rate limits
- `SEARXNG_URL` / `TAVILY_API_KEY` — custom web search backends
- `BLOCKED_DOMAINS` — extra comma-separated domains to exclude

---

## Safety & Responsible Use

AliSpi is built for **constructive learning, engineering, and research**:
- **Strict SafeSearch** is enforced on web search connectors (`kp=1` on DuckDuckGo, `safesearch=2` on SearXNG, `include_over_18=off` on Reddit).
- **Pre-crawl query guardrails & domain filtering** (`backend/alispi/safety.py`) block harmful, illegal, darknet (`.onion`/`.i2p`), and adult/NSFW queries and domains before crawling.
- The backend runs locally on `127.0.0.1` and there is no AliSpi server. Your queries do go to the search engines, sites and translation service that AliSpi uses, and to your LLM provider if you add a key.
- API keys entered in Settings are stored in the macOS Keychain.

### Disclaimer

AliSpi is an open-source local research client provided **"AS IS"** under the MIT License without warranty of any kind. The author does **not** host, store, mirror, or control any third-party websites, videos, repositories, or external search results displayed by the application. Users are solely responsible for how they use this software and for complying with all applicable laws and third-party Terms of Service. Please report security issues or abusive domains via [SECURITY.md](SECURITY.md).

---

## License

MIT — see [LICENSE](LICENSE).
