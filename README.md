# 🕷️ Arachnid — Multilingual Desktop Spider Crawler

An open-source **multilingual web, GitHub & video crawler** with a **native macOS SwiftUI overlay** where a procedural 8-legged IK spider (or a 3-spider swarm) literally crawls out of a floating search portal across your desktop windows while searching the internet in **EN, ZH, JA, DE, KO, and RU** and translating every result into **Russian or English**.

Works **100% free out of the box (Zero-Key Mode)**, with optional **BYOK (Bring Your Own Key)** support for **Gemini, OpenAI, OpenRouter, Ollama, GitHub Token, SearXNG, and Tavily**.

---

## Features

- **Native macOS Desktop Overlay (`SwiftUI` + `AppKit`, macOS 14+)**
  - Click-through full-screen transparent overlay (`ignoresMouseEvents = true`) — spiders crawl right over your real apps without blocking clicks.
  - Procedural **8-legged 2-bone Inverse Kinematics** spider animation with alternating tetrapod gait, glowing eyes tracking targets/cursor, silk draglines, and data packets reeling back to your floating HUD portal.
  - **1 Spider** or **Swarm ×3** mode + Menu Bar controller.
- **Multilingual Real-Time Backend (`Python` + `FastAPI` + `WebSockets`)**
  - Expands your query in parallel across **EN, ZH, JA, DE, KO, RU**.
  - **GitHub Connector:** Searches repositories via GitHub REST API and reads `README.md` excerpts + clone commands.
  - **YouTube Connector:** Searches multilingual videos and extracts real captions/timestamps when available (zero API key required).
  - **Global Web & Tech Connectors:** DuckDuckGo multi-region search, Qiita (Japanese engineering), Hacker News (Algolia), arXiv (research papers), multilingual Wikipedia, plus optional **SearXNG** / **Tavily** and live HTML content extraction.
  - **Instant Translation & Cross-Lingual Synthesis:** Works out of the box with zero API keys, and upgrades automatically when you configure Gemini, OpenAI/OpenRouter, or local Ollama via `.env` or the in-app Settings sheet.

---

## Architecture

```text
┌──────────────────────────────────────────────────────────┐
│  macOS Native App (SwiftUI + AppKit)                     │
│  • Floating Glass Search HUD + Results Drawer            │
│  • Full-Screen Transparent IK Spider Overlay (60–120fps) │
└───────────────────────────▲──────────────────────────────┘
                            │ WebSocket (ws://127.0.0.1:8765/ws/crawl)
                            ▼
┌──────────────────────────────────────────────────────────┐
│  Python Async Backend (FastAPI + httpx + asyncio)        │
│  1. Query Expansion (EN · ZH · JA · DE · KO · RU)        │
│  2. Parallel Discovery (GitHub · YouTube · Web · Qiita   │
│     · Hacker News · arXiv · Wikipedia · SearXNG)         │
│  3. Deep Crawl (README · Video CC · Clean HTML)          │
│  4. Translation & Synthesis (Zero-Key or BYOK LLM)       │
└──────────────────────────────────────────────────────────┘
```

---

## Quick Start (macOS 14+)

```bash
git clone https://github.com/Alizhan-T/crawler.git
cd crawler
chmod +x run.sh
./run.sh
```

`run.sh` automatically creates a Python `.venv`, installs backend dependencies, launches the FastAPI server on `127.0.0.1:8765`, builds the SwiftUI macOS overlay, and starts **Arachnid**.

### Run Backend Only (REST / WebSocket API)

```bash
cd backend
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
python run_server.py
```

Interactive OpenAPI docs: `http://127.0.0.1:8765/docs`

### Run Backend Tests

```bash
cd backend
.venv/bin/pytest -v
```

---

## Optional BYOK Configuration

Copy `.env.example` to `.env` (or open the gear icon inside the macOS HUD):

```bash
cp .env.example .env
```

Supported providers (all optional):
- `GEMINI_API_KEY` — Google Gemini (`gemini-2.5-flash`)
- `OPENAI_API_KEY` + `OPENAI_BASE_URL` — OpenAI, OpenRouter, Groq, DeepSeek, etc.
- `OLLAMA_MODEL` + `OLLAMA_URL` — 100% local offline LLM
- `GITHUB_TOKEN` — higher GitHub API rate limits
- `SEARXNG_URL` / `TAVILY_API_KEY` — custom web search backends

---

## Safety & Responsible Use

Arachnid is built for **constructive learning, engineering, and research**:
- **Strict SafeSearch** is enforced on web search connectors (`kp=1` on DuckDuckGo, `safesearch=2` on SearXNG).
- **Pre-crawl query guardrails & domain filtering** (`backend/arachnid/safety.py`) block harmful, illegal, darknet (`.onion`/`.i2p`), and adult/NSFW queries and domains before crawling.
- You can extend the domain blocklist via `BLOCKED_DOMAINS` in `.env`.
- Everything runs locally on `127.0.0.1` — your queries, screen, and optional BYOK API keys stay on your machine.

### Disclaimer

Arachnid is an open-source local research client provided **"AS IS"** under the MIT License without warranty of any kind. The author does **not** host, store, mirror, or control any third-party websites, videos, repositories, or external search results displayed by the application. Users are solely responsible for how they use this software and for complying with all applicable laws and third-party Terms of Service. Please report security issues or abusive domains via [SECURITY.md](SECURITY.md).

---

## License

MIT — see [LICENSE](LICENSE).
