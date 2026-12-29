#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKEND_DIR="$ROOT_DIR/backend"
MACOS_DIR="$ROOT_DIR/macos/AliSpi"
VENV_DIR="$BACKEND_DIR/.venv"
PORT="${ALISPI_PORT:-8765}"

echo "🕷️  AliSpi — Multilingual Spider Crawler"

# 1. Prepare Python backend venv if missing
if [ ! -d "$VENV_DIR" ]; then
  echo "→ Creating Python virtual environment..."
  python3 -m venv "$VENV_DIR"
fi

if ! "$VENV_DIR/bin/python" -c "import fastapi, httpx, bs4, uvicorn, ddgs, playwright, keyring, imageio_ffmpeg, yt_dlp_ejs" 2>/dev/null; then
  echo "→ Installing backend dependencies..."
  "$VENV_DIR/bin/pip" install -q -r "$BACKEND_DIR/requirements.txt"
fi

# 2. Start local FastAPI + WebSocket backend
echo "→ Starting backend on http://127.0.0.1:$PORT ..."
(
  cd "$BACKEND_DIR"
  exec "$VENV_DIR/bin/python" run_server.py
) &
BACKEND_PID=$!

cleanup() {
  echo ""
  echo "→ Stopping AliSpi backend (PID $BACKEND_PID)..."
  kill "$BACKEND_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# Wait until backend is ready
for _ in $(seq 1 25); do
  if curl -sf "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.25
done

# 3. Build & launch native macOS SwiftUI spider overlay app
echo "→ Building & launching native macOS AliSpi overlay..."
cd "$MACOS_DIR"
swift build
exec "$MACOS_DIR/.build/debug/AliSpi"
