# LikeC4 MCP server over streamable HTTP, with the architecture/ model baked in.
# Build (CI later), context = REPO ROOT so that architecture/ is available:
#   docker build -f apps/likec4/Dockerfile -t ghcr.io/kicadaiplayground/likec4-mcp:1.61.1-1 .
# @likec4/mcp 1.61.1: `--http` = streamable HTTP, endpoint /mcp, health /health, binds 0.0.0.0, no authentication of its own
# (the gateway is the only caller; keep this ClusterIP and behind a NetworkPolicy). Default port 33335.
FROM node:24-bookworm-slim@sha256:873f586f3794f52281bd039bf02c048a0be08fde619338f9941bad1eb6b34530
COPY apps/likec4/package.json apps/likec4/package-lock.json /opt/mcp/
RUN cd /opt/mcp && npm ci --no-audit --no-fund && npm cache clean --force
ENV PATH="/opt/mcp/node_modules/.bin:${PATH}"
COPY architecture /workspace
ENV LIKEC4_WORKSPACE=/workspace HOME=/tmp
USER 10001:10001
EXPOSE 33335
# no --no-watch: in 1.61.1 the HTTP listener is unref()ed, so with the file watcher off the process exits right after start
CMD ["likec4-mcp", "--http", "--port=33335"]
