#!/bin/sh
# Container entrypoint: the Next app plus the MCP server.
#
# The application source is bind-mounted at /app, so this script works from the
# mounted checkout. Dependencies live in named volumes and are reinstalled only
# when pnpm-lock.yaml changes; the MCP bundle is rebuilt on every start.
#
# On deployments where the checkout is owned by a different uid than the data
# (for example the old server setup uses uid 989 for data while the repo is
# owned by the SSH user), the container starts as root just long enough to run
# pnpm install and then drops to LLM_WIKI_RUN_UID/LLM_WIKI_RUN_GID. pnpm
# unconditionally chmods workspace bin files during install, which needs root
# when the bind-mounted checkout is not owned by the runtime uid.
#
# The MCP server has to run as its own process so it keeps serving while no
# browser tab is open, and so a crash in one cannot take the other down. It is
# started first and torn down whenever the app exits, so `docker stop` does not
# leave a stray listener holding port 5040.
set -eu

cd /app

RUN_UID="${LLM_WIKI_RUN_UID:-}"
RUN_GID="${LLM_WIKI_RUN_GID:-$RUN_UID}"

run_as_app() {
  if [ -n "$RUN_UID" ] && [ "$(id -u)" = "0" ]; then
    setpriv --reuid="$RUN_UID" --regid="$RUN_GID" --clear-groups "$@"
  else
    "$@"
  fi
}

if [ "$(id -u)" = "0" ] && [ -n "$RUN_UID" ]; then
  # Make the writable volumes usable by the dropped-privilege app user.
  chown -R "$RUN_UID:$RUN_GID" \
    /app/apps/web/.next /app/packages/mcp/dist \
    /app/node_modules /app/apps/web/node_modules \
    /app/packages/core/node_modules /app/packages/ingestion/node_modules \
    /app/packages/llm/node_modules /app/packages/mcp/node_modules 2>/dev/null || true
fi

STATE_DIR="${LLM_WIKI_CONFIG_DIR:-/data/config}"
HASH_FILE="$STATE_DIR/.docker-deps-hash"
LOCK_HASH="$(sha256sum pnpm-lock.yaml | cut -d' ' -f1)"

if [ ! -d node_modules/.pnpm ] || [ "$(cat "$HASH_FILE" 2>/dev/null || true)" != "$LOCK_HASH" ]; then
  echo "[entrypoint] Installing dependencies from the mounted source..."
  pnpm install --frozen-lockfile --prefer-offline --store-dir=/pnpm/store

  # pnpm chmods workspace bin targets during install. Keep the checkout's mode
  # stable and hand the installed volumes to the runtime uid.
  chmod 644 /app/packages/mcp/bin/llm-wiki-mcp.mjs 2>/dev/null || true
  if [ "$(id -u)" = "0" ] && [ -n "$RUN_UID" ]; then
    chown -R "$RUN_UID:$RUN_GID" \
      /app/node_modules /app/apps/web/node_modules \
      /app/packages/core/node_modules /app/packages/ingestion/node_modules \
      /app/packages/llm/node_modules /app/packages/mcp/node_modules 2>/dev/null || true
  fi

  if [ -d "$STATE_DIR" ] && [ -w "$STATE_DIR" ]; then
    printf '%s\n' "$LOCK_HASH" > "$HASH_FILE"
    if [ "$(id -u)" = "0" ] && [ -n "$RUN_UID" ]; then
      chown "$RUN_UID:$RUN_GID" "$HASH_FILE" 2>/dev/null || true
    fi
  fi
fi

echo "[entrypoint] Building the MCP server from the mounted source..."
run_as_app pnpm --filter @llm-wiki/mcp build

run_as_app node packages/mcp/bin/llm-wiki-mcp.mjs &
MCP_PID=$!

shutdown() {
  kill "$MCP_PID" 2>/dev/null || true
  wait "$MCP_PID" 2>/dev/null || true
}
trap shutdown INT TERM EXIT

run_as_app pnpm --filter @llm-wiki/web exec next dev --hostname 0.0.0.0 --port 3000 &
APP_PID=$!
wait "$APP_PID"
