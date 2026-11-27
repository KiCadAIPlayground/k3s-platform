# Static landscape site: landscape2 builds landscape/ (data, settings, logos), nginx-unprivileged serves the result.
# Build (CI later), context = REPO ROOT:
#   docker build -f apps/landscape/Dockerfile -t ghcr.io/kicadaiplayground/landscape:<git-sha> .
# landscape2 pinned by digest (the registry has no 1.1.0 tag; `latest` tracks main and reports 1.1.0; pulled 2026-11-27).
FROM ghcr.io/cncf/landscape2@sha256:5057ec9d3a18bff4cc6479ffe22c1a76fbf7950659ccfafc8ddb341c70d8c21e AS build
USER root
COPY landscape /landscape
# GitHub data (stars, contributors, license, releases, activity) for every item with repo_url: landscape2 reads
# GITHUB_TOKENS. The token is a BuildKit secret (CI passes its own GITHUB_TOKEN), mounted only for this RUN, never in a layer.
# Without it (local builds) the site still builds, just without repository details.
RUN --mount=type=secret,id=github_token \
    if [ -s /run/secrets/github_token ]; then export GITHUB_TOKENS="$(cat /run/secrets/github_token)"; fi; \
    landscape2 build --data-file /landscape/landscape.yml --settings-file /landscape/settings.yml \
      --logos-path /landscape/logos --output-dir /out

FROM docker.io/nginxinc/nginx-unprivileged:1.31.7-alpine@sha256:b5047b9b76845eac124358373c6852377c52e4b05834a47647e955dd91cb8f1e
COPY --from=build /out /usr/share/nginx/html
COPY landscape/favicon.png /usr/share/nginx/html/favicon.png
USER root
COPY apps/landscape/nginx-cache.conf /etc/nginx/conf.d/00-cache-map.conf
# revalidate data/HTML on every load (see nginx-cache.conf); add_header in the default server block
RUN sed -i 's|^\(\s*location / {\)|\1\n        add_header Cache-Control $landscape_cache always;|' /etc/nginx/conf.d/default.conf \
 && grep -q landscape_cache /etc/nginx/conf.d/default.conf
USER 101
