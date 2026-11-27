# Interactive LikeC4 site (`likec4 build` of architecture/) served by nginx-unprivileged at architecture.gedicke.dev.
# Build (CI later), context = REPO ROOT:
#   docker build -f apps/architecture/Dockerfile -t ghcr.io/kicadaiplayground/architecture-site:<git-sha> .
FROM node:24-bookworm-slim@sha256:873f586f3794f52281bd039bf02c048a0be08fde619338f9941bad1eb6b34530 AS build
COPY apps/architecture/package.json apps/architecture/package-lock.json /opt/likec4/
RUN cd /opt/likec4 && npm ci --no-audit --no-fund
ENV PATH="/opt/likec4/node_modules/.bin:${PATH}" HOME=/tmp
COPY architecture /architecture
# hash history: deep links work on a plain static server (https://architecture.gedicke.dev/#/view/<id>)
RUN likec4 build --use-hash-history /architecture -o /out

FROM docker.io/nginxinc/nginx-unprivileged:1.31.7-alpine@sha256:b5047b9b76845eac124358373c6852377c52e4b05834a47647e955dd91cb8f1e
COPY --from=build /out /usr/share/nginx/html
