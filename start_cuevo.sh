#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

if [ ! -d "backend/.venv" ]; then
  echo "[Cuevo] Creating Python virtual environment..."
  python3 -m venv backend/.venv
  backend/.venv/bin/python -m pip install --upgrade pip
  if [ "$(uname -s)" = "Darwin" ]; then
    backend/.venv/bin/pip install -r backend/requirements-macos.txt || backend/.venv/bin/pip install -r backend/requirements.txt
  else
    backend/.venv/bin/pip install -r backend/requirements.txt
  fi
fi

if [ ! -f "desktop/dist/index.html" ] && command -v npm >/dev/null 2>&1; then
  echo "[Cuevo] Building desktop UI..."
  (cd desktop && npm install && npm run build)
fi

echo "[Cuevo] Starting server on http://localhost:8765"
(sleep 2 && (command -v open >/dev/null 2>&1 && open http://localhost:8765 || command -v xdg-open >/dev/null 2>&1 && xdg-open http://localhost:8765 || true)) &
cd backend
exec .venv/bin/python -m uvicorn app.main:app --host 0.0.0.0 --port 8765
