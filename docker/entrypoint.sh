#!/bin/sh
# Container entrypoint: the Next app plus the MCP server.
#
# The application source is bind-mounted at /app, so this script works from the
# mounted checkout. Dependencies live in named volumes and are reinstalled only
# when pnpm-lock.yaml changes; the MCP bundle is rebuilt on every start.
#
# The MCP server has to run as its own process so it keeps serving while no
# browser tab is open, and so a crash in one cannot take the other down. It is
# started first and torn down whenever the app exits, so `docker stop` does not
# leave a stray listener holding port 5040.
set -eu

cd /app

STATE_DIR="${LLM_WIKI_CONFIG_DIR:-/data/config}"
HASH_FILE="$STATE_DIR/.docker-deps-hash"
LOCK_HASH="$(sha256sum pnpm-lock.yaml | cut -d' ' -f1)"

if [ ! -d node_modules/.pnpm ] || [ "$(cat "$HASH_FILE" 2>/dev/null || true)" != "$LOCK_HASH" ]; then
  echo "[entrypoint] Installing dependencies from the mounted source..."
  pnpm install --frozen-lockfile --prefer-offline --store-dir=/pnpm/store
  if [ -d "$STATE_DIR" ] && [ -w "$STATE_DIR" ]; then
    printf '%s\n' "$LOCK_HASH" > "$HASH_FILE"
  fi
fi

echo "[entrypoint] Building the MCP server from the mounted source..."
pnpm --filter @llm-wiki/mcp build

node packages/mcp/bin/llm-wiki-mcp.mjs &
MCP_PID=$!

shutdown() {
  kill "$MCP_PID" 2>/dev/null || true
  wait "$MCP_PID" 2>/dev/null || true
}
trap shutdown INT TERM EXIT

pnpm --filter @llm-wiki/web exec next dev --hostname 0.0.0.0 --port 3000 &
APP_PID=$!
wait "$APP_PID"
