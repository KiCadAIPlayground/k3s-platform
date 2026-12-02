# D2 playground (github.com/d2lang/d2-playground, formerly terrastruct/): Monaco editor + live rendering, D2 compiled to
# WebAssembly (D2.js) and run in the browser. Static site, no backend. Nothing from this repo is copied in.
# Build (CI: .github/workflows/images.yml):
#   docker build -f apps/d2-playground/Dockerfile apps/d2-playground
FROM docker.io/library/node:24.23.0-alpine@sha256:da569d43a16b0fb87cfd57abdbf55e8bf7175a19683ebca4328bbddb68061a4c AS build
# Upstream has no releases or tags: pin a master commit (2026-11-30, D2.js 0.3.0 = D2 v0.10.1).
# Bump together with the tag in images.yml and apps/d2-playground/d2-playground.yaml.
ARG D2_PLAYGROUND_REF=e229a1f8ba56248b65d7383a73e45fb31de7fbf9
RUN apk add --no-cache git
WORKDIR /src
RUN git init -q . && git remote add origin https://github.com/d2lang/d2-playground.git \
 && git fetch -q --depth 1 origin "$D2_PLAYGROUND_REF" && git checkout -q FETCH_HEAD \
 && git submodule update -q --init --depth 1 src/js/d2-vscode
# Upstream imports @d2lang/d2@nightly from unpkg.com on every page load and only falls back to the lockfile-pinned copy
# it ships as /build/d2-fallback.js. Load that copy directly: no third-party request, the compiler version is pinned.
RUN sed -i 's|https://unpkg.com/@d2lang/d2@nightly/dist/browser/index.js|/build/d2-fallback.js|' src/js/main.js \
 && ! grep -q unpkg.com src/js/main.js
# Upstream's own production build (vercel.json): yarn 1.22.22 with the lockfile, esbuild 0.16.17, output in dist/.
RUN npx --yes --package=yarn@1.22.22 -- yarn --cwd src/js install --frozen-lockfile --non-interactive \
 && ./ci/vercel-build.sh

FROM docker.io/nginxinc/nginx-unprivileged:1.31.7-alpine@sha256:b5047b9b76845eac124358373c6852377c52e4b05834a47647e955dd91cb8f1e
COPY --from=build /src/dist /usr/share/nginx/html
USER root
# Upstream emits no content-hashed filenames (build/out.js, build/d2-fallback.js, ...), so nothing may be cached as
# immutable: every file revalidates (ETag, 304), as on play.d2lang.com. Add an immutable rule here if upstream starts hashing.
RUN sed -i 's|^\(\s*location / {\)|\1\n        add_header Cache-Control "no-cache" always;|' /etc/nginx/conf.d/default.conf \
 && grep -q 'Cache-Control "no-cache"' /etc/nginx/conf.d/default.conf
USER 101
