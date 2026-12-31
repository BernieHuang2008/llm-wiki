# syntax=docker/dockerfile:1.7

# This image only provides the runtime and native build toolchain. The project
# source is bind-mounted from the repository into /app by docker-compose.yml,
# so code changes never require rebuilding the image.

FROM node:20-bookworm-slim
ENV PNPM_HOME=/pnpm
ENV PATH=$PNPM_HOME:$PATH
ENV NEXT_TELEMETRY_DISABLED=1
ENV PORT=3000
ENV HOSTNAME=0.0.0.0
# Bind the MCP server to every interface: inside a container, 127.0.0.1 is
# unreachable from the host even with -p 5040:5040. `allowRemote` in
# Settings → MCP still has to be on before an unauthenticated request is let in.
ENV LLM_WIKI_MCP_HOST=0.0.0.0
WORKDIR /app

# Native build deps stay in the image because `pnpm install` runs at container
# startup into mounted volumes.
RUN apt-get update \
  && apt-get install -y --no-install-recommends \
    python3 make g++ pkg-config libsecret-1-dev \
  && rm -rf /var/lib/apt/lists/*

RUN corepack enable

# The base image already ships a `node` user with uid/gid 1000. Reuse it
# instead of creating another uid 1000 account.
# Mount points for the named volumes in docker-compose.yml. They are created
# here so the runtime user owns them once the volumes are initialized.
RUN mkdir -p \
    /app/node_modules \
    /app/apps/web/node_modules \
    /app/packages/core/node_modules \
    /app/packages/ingestion/node_modules \
    /app/packages/llm/node_modules \
    /app/packages/mcp/node_modules \
    /app/apps/web/.next \
    /app/packages/mcp/dist \
    /pnpm/store \
    /data/wiki /data/config /.llm-wiki \
  && chown -R node:node /app /pnpm /data/wiki /data/config /.llm-wiki \
  && chmod -R 777 /.llm-wiki

VOLUME ["/data/wiki"]
EXPOSE 3000 5040

USER node
ENTRYPOINT ["sh", "/app/docker/entrypoint.sh"]
