# Image for the k8s-d2 CronJob (built and pushed by CI later; context = this directory):
#   docker build -t ghcr.io/kicadaiplayground/k8s-d2-render:0.6.1-1 apps/d2/image
# k8sdd (vieitesss/k8s-d2 v0.6.1, our fork: KiCadAIPlayground/k8s-d2) lists Secrets and ConfigMaps (to count them) and fails without
# that right. We refuse the job any access to both, so forbidden-secrets.patch makes a Forbidden answer count as 0. Drop the patch once upstream
# (or our fork) has the change.
FROM golang:1.24-alpine3.22@sha256:3641e0d9b931dc4f2f185dcd669c4679670e9277c8166a838ddb98a2d4389cb5 AS build
RUN apk add --no-cache git patch
# pinned by commit (v0.6.1 = 6a31b5f6335c2a8f7d87d9700357294e8c94f703), not by tag
RUN git init -q /src && git -C /src fetch -q --depth 1 https://github.com/vieitesss/k8s-d2 6a31b5f6335c2a8f7d87d9700357294e8c94f703 && git -C /src checkout -q FETCH_HEAD
COPY forbidden-secrets.patch /tmp/
WORKDIR /src
RUN patch -p1 < /tmp/forbidden-secrets.patch && CGO_ENABLED=0 go build -trimpath -o /out/k8sdd .

FROM alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
ARG TARGETARCH
ARG D2_VERSION=0.9.0
RUN apk add --no-cache git ca-certificates curl
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) sha=5669ddc46b99e942cc96078f4a4e36d5e62103348f4c05179ede27802fdd87a9;; \
      arm64) sha=ac2c028697199479acb321db1e3d68caee9f2ba492ed73caa3cd13f3829bf913;; \
      *) echo "unsupported arch $TARGETARCH" >&2; exit 1;; \
    esac; \
    curl -fsSL -o /tmp/d2.tgz "https://github.com/terrastruct/d2/releases/download/v${D2_VERSION}/d2-v${D2_VERSION}-linux-${TARGETARCH}.tar.gz"; \
    echo "$sha  /tmp/d2.tgz" | sha256sum -c -; \
    tar -xzf /tmp/d2.tgz -C /tmp; install -m 0755 "/tmp/d2-v${D2_VERSION}/bin/d2" /usr/local/bin/d2; rm -rf /tmp/d2.tgz "/tmp/d2-v${D2_VERSION}"
COPY --from=build /out/k8sdd /usr/local/bin/k8sdd
COPY render.sh /usr/local/bin/render.sh
RUN chmod 0755 /usr/local/bin/render.sh
USER 10001:10001
ENV HOME=/tmp
ENTRYPOINT ["/usr/local/bin/render.sh"]
