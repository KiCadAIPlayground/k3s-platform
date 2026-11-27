# Builder image for apps/docs-site (built and pushed by CI later; build context = this directory):
#   docker build -t ghcr.io/kicadaiplayground/docs-builder:1.0.0 apps/docs-site/builder
# Contents: git, MkDocs + Material + d2/likec4/awesome-pages plugins, d2 binary, LikeC4 CLI, graphviz, build.sh.
FROM node:24-bookworm-slim@sha256:873f586f3794f52281bd039bf02c048a0be08fde619338f9941bad1eb6b34530
ARG TARGETARCH
ARG D2_VERSION=0.9.0
ARG LIKEC4_VERSION=1.61.1
RUN apt-get update \
 && apt-get install -y --no-install-recommends git ca-certificates curl python3 python3-venv graphviz \
 && rm -rf /var/lib/apt/lists/*
# d2 release tarballs publish no checksum file; these are the sha256 of the v0.9.0 linux tarballs
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) sha=5669ddc46b99e942cc96078f4a4e36d5e62103348f4c05179ede27802fdd87a9;; \
      arm64) sha=ac2c028697199479acb321db1e3d68caee9f2ba492ed73caa3cd13f3829bf913;; \
      *) echo "unsupported arch $TARGETARCH" >&2; exit 1;; \
    esac; \
    curl -fsSL -o /tmp/d2.tgz "https://github.com/terrastruct/d2/releases/download/v${D2_VERSION}/d2-v${D2_VERSION}-linux-${TARGETARCH}.tar.gz"; \
    echo "$sha  /tmp/d2.tgz" | sha256sum -c -; \
    tar -xzf /tmp/d2.tgz -C /tmp; \
    install -m 0755 "/tmp/d2-v${D2_VERSION}/bin/d2" /usr/local/bin/d2; \
    rm -rf /tmp/d2.tgz "/tmp/d2-v${D2_VERSION}"
RUN npm install -g "likec4@${LIKEC4_VERSION}" && npm cache clean --force
COPY requirements.txt /tmp/requirements.txt
RUN python3 -m venv /opt/venv && /opt/venv/bin/pip install --no-cache-dir -r /tmp/requirements.txt && rm /tmp/requirements.txt
ENV PATH="/opt/venv/bin:${PATH}" HOME=/tmp
COPY build.sh /usr/local/bin/build.sh
RUN chmod 0755 /usr/local/bin/build.sh
USER 10001:10001
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/build.sh"]
