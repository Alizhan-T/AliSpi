#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v docker >/dev/null 2>&1; then
  echo "❌ Docker is required for local SearXNG (70+ engines). Install Docker Desktop or Colima first."
  exit 1
fi

echo "🌐 Starting local SearXNG metasearch on http://127.0.0.1:8080 ..."
cd "$ROOT_DIR/searxng"
docker compose up -d
echo "✅ SearXNG ready! Add SEARXNG_URL=http://127.0.0.1:8080 to your .env (or paste it in Arachnid Settings)."
