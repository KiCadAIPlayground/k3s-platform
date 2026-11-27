# ONE builder image for BOTH site variants (apps/docs-site). Built and pushed by CI later; context = this directory:
#   docker build -t ghcr.io/kicadaiplayground/docs-builder:1.1.0 apps/docs-site/builder
# Why one image: the git clone, the D2/LikeC4 pre-render and the shell glue are shared; the two Python toolchains live in separate
# venvs (MkDocs+Material+plugins vs Zensical), so their pins cannot conflict. Image size is the only cost.
# Digest pinning of the base image: done. Python deps: hash-locked (--require-hashes). npm: package-lock.json + npm ci.
FROM node:24-bookworm-slim@sha256:873f586f3794f52281bd039bf02c048a0be08fde619338f9941bad1eb6b34530
ARG TARGETARCH
ARG D2_VERSION=0.9.0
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
COPY package.json package-lock.json /opt/likec4/
RUN cd /opt/likec4 && npm ci --no-audit --no-fund && npm cache clean --force
ENV PATH="/opt/likec4/node_modules/.bin:${PATH}"
COPY requirements-mkdocs.txt requirements-zensical.txt /tmp/
RUN python3 -m venv /opt/venv-mkdocs && /opt/venv-mkdocs/bin/pip install --no-cache-dir --require-hashes -r /tmp/requirements-mkdocs.txt \
 && python3 -m venv /opt/venv-zensical && /opt/venv-zensical/bin/pip install --no-cache-dir --require-hashes -r /tmp/requirements-zensical.txt \
 && rm /tmp/requirements-*.txt
ENV HOME=/tmp NO_MKDOCS_2_WARNING=1
COPY build.sh prerender.py /usr/local/bin/
RUN chmod 0755 /usr/local/bin/build.sh /usr/local/bin/prerender.py
USER 10001:10001
WORKDIR /work
ENTRYPOINT ["/usr/local/bin/build.sh"]
