#!/usr/bin/env bash
# Sistema POS — abre el programa en su propia ventana (Linux/Mac).
# Arranca el sistema con Docker si no está corriendo.
set -e
cd "$(dirname "$0")"

URL="http://localhost:8000"

if ! curl -fsS "$URL/health" > /dev/null 2>&1; then
  echo "El sistema no está corriendo; arrancándolo con Docker..."
  docker compose up -d
  for _ in $(seq 1 45); do
    sleep 2
    if curl -fsS "$URL/health" > /dev/null 2>&1; then break; fi
  done
fi

# Ventana de aplicación con Chrome/Chromium/Edge; si no hay, navegador normal.
for browser in google-chrome chromium chromium-browser microsoft-edge; do
  if command -v "$browser" > /dev/null 2>&1; then
    "$browser" --app="$URL" --window-size=1280,800 > /dev/null 2>&1 &
    exit 0
  fi
done
xdg-open "$URL" 2>/dev/null || open "$URL"
