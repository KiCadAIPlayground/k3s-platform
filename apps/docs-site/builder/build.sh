#!/bin/sh
# docs-site builder. One pre-render step, two site variants from the same content:
#   site A  MkDocs + Material + plugins (d2, likec4 interactive embeds, awesome-pages)  -> $SITE_DIR/mkdocs/current
#   site B  Zensical (no d2/likec4 plugins): diagram fences are replaced by pre-rendered SVGs -> $SITE_DIR/zensical/current
# MODE=serve (default): loop every $INTERVAL s, read-only token. MODE=push: one shot, renders and commits diagram SVGs back
# into the wiki repo with a SEPARATE write token (own CronJob, own Secret; the serving builder never holds write access).
# Env: WIKI_REPO PLATFORM_REPO (https), BRANCH (main), INTERVAL (300), ONCE=1, SITE_DIR (/site), WORK (/work),
#      MKDOCS_CONFIG (/config/mkdocs.yml), ZENSICAL_CONFIG (/config/mkdocs.zensical.yml; docs-b/build-b are relative to $WORK), KROKI_URL (optional),
#      GIT_TOKEN_FILE (/secrets/token), PUSH_TOKEN_FILE (/push/token, MODE=push only)
# Tokens are read by a GIT_ASKPASS helper from a file: never in argv, never in a URL.
set -eu
WIKI_REPO="${WIKI_REPO:-https://github.com/KiCadAIPlayground/wiki.git}"
PLATFORM_REPO="${PLATFORM_REPO:-https://github.com/KiCadAIPlayground/k3s-platform.git}"
BRANCH="${BRANCH:-main}"; INTERVAL="${INTERVAL:-300}"; SITE_DIR="${SITE_DIR:-/site}"; WORK="${WORK:-/work}"; MODE="${MODE:-serve}"
MKDOCS_CONFIG="${MKDOCS_CONFIG:-/config/mkdocs.yml}"; ZENSICAL_CONFIG="${ZENSICAL_CONFIG:-/config/mkdocs.zensical.yml}"
GIT_TOKEN_FILE="${GIT_TOKEN_FILE:-/secrets/token}"; PUSH_TOKEN_FILE="${PUSH_TOKEN_FILE:-/push/token}"
export GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL="$WORK/.gitconfig"
mkdir -p "$WORK" "$SITE_DIR"

askpass() { # $1 = token file -> helper script path
  f="$WORK/askpass-$(basename "$(dirname "$1")")-$(basename "$1").sh"
  printf '#!/bin/sh\ncase "$1" in Username*) echo x-access-token;; *) cat "%s";; esac\n' "$1" > "$f"; chmod 700 "$f"; echo "$f"
}
sync_repo() { # url dir tokenfile
  if [ -d "$2/.git" ]; then GIT_ASKPASS="$(askpass "$3")" git -C "$2" fetch --depth 1 -q origin "$BRANCH" && git -C "$2" reset -q --hard FETCH_HEAD
  else rm -rf "${2:?}"; GIT_ASKPASS="$(askpass "$3")" git clone --depth 1 -q -b "$BRANCH" "$1" "$2"; fi
}

# step 1 (shared): D2 sources and LikeC4 views -> SVG inside $1 (a docs tree)
render_diagrams() {
  d="$1"
  find "$d/assets/diagrams" -name '*.d2' 2>/dev/null | while read -r f; do
    d2 --layout=elk "$f" "${f%.d2}.svg" >/dev/null 2>&1 || echo "warn: d2 failed for $f"
  done
  mkdir -p "$d/assets/diagrams/architecture" "$WORK/gen"; rm -f "$WORK"/gen/*.d2
  likec4 gen d2 "$d/architecture" -o "$WORK/gen" >/dev/null 2>&1 || echo "warn: likec4 gen d2 failed"
  for f in "$WORK"/gen/*.d2; do
    [ -f "$f" ] || continue
    d2 --layout=elk "$f" "$d/assets/diagrams/architecture/$(basename "${f%.d2}").svg" >/dev/null 2>&1 || echo "warn: d2 failed for $f"
  done
}
assemble() { # -> $WORK/docs-src
  rm -rf "${WORK:?}/docs-src"; mkdir -p "$WORK/docs-src"
  (cd "$WORK/wiki" && tar --exclude=.git -cf - .) | (cd "$WORK/docs-src" && tar -xf -)
  cp -a "$WORK/platform/architecture" "$WORK/docs-src/architecture"
  # Wiki.js names the home page home.md; MkDocs/Zensical want index.md
  [ -f "$WORK/docs-src/index.md" ] || { [ -f "$WORK/docs-src/home.md" ] && cp "$WORK/docs-src/home.md" "$WORK/docs-src/index.md"; } || true
}
publish() { # $1 = built dir, $2 = site name
  new="$SITE_DIR/$2/site-$(date +%s)"; mkdir -p "$SITE_DIR/$2"; cp -a "$1" "$new"
  ln -sfn "$new" "$SITE_DIR/$2/current.tmp" && mv -T "$SITE_DIR/$2/current.tmp" "$SITE_DIR/$2/current"
  for old in "$SITE_DIR/$2"/site-*; do [ "$old" = "$new" ] || rm -rf "$old"; done
}

build_serve() {
  sync_repo "$WIKI_REPO" "$WORK/wiki" "$GIT_TOKEN_FILE"
  sync_repo "$PLATFORM_REPO" "$WORK/platform" "$GIT_TOKEN_FILE"
  rev="$(git -C "$WORK/wiki" rev-parse --short HEAD)-$(git -C "$WORK/platform" rev-parse --short HEAD)"
  if [ -f "$WORK/last-rev" ] && [ "$(cat "$WORK/last-rev")" = "$rev" ] && [ -z "${FORCE:-}" ]; then echo "up to date ($rev)"; return 0; fi
  # a ```kroki block without our server= would ship a request to the public kroki.io: do not build at all (lint lives in k3s-platform)
  sh "$WORK/platform/scripts/lint-wiki-kroki.sh" "$WORK/wiki" || { echo "error: kroki lint failed, kept the previous sites"; return 1; }
  assemble
  render_diagrams "$WORK/docs-src"                                             # step 1 (shared)
  # site A: MkDocs keeps the fences; its d2/likec4 plugins draw them (likec4 embeds are interactive)
  rm -rf "${WORK:?}/docs-a" "${WORK:?}/build-a"; cp -a "$WORK/docs-src" "$WORK/docs-a"
  if DOCS_DIR="$WORK/docs-a" PATH="/opt/venv-mkdocs/bin:$PATH" mkdocs build -q -f "$MKDOCS_CONFIG" -d "$WORK/build-a"; then publish "$WORK/build-a" mkdocs; else echo "warn: MkDocs build failed, kept the previous site"; fi
  # site B: Zensical; fences become <img> of pre-rendered SVGs (also kroki blocks, through the self-hosted Kroki)
  rm -rf "${WORK:?}/docs-b" "${WORK:?}/build-b"; cp -a "$WORK/docs-src" "$WORK/docs-b"
  prerender.py "$WORK/docs-b" || echo "warn: prerender failed"
  cp "$ZENSICAL_CONFIG" "$WORK/zensical.yml"   # Zensical wants docs_dir and site_dir inside the config's own directory
  if (cd "$WORK" && /opt/venv-zensical/bin/zensical build -c -f "$WORK/zensical.yml"); then publish "$WORK/build-b" zensical   
  else echo "warn: Zensical build failed, kept the previous site"; fi
  echo "$rev" > "$WORK/last-rev"; echo "published $rev"
}

build_push() { # render diagrams and commit them to the wiki repo (write token)
  sync_repo "$WIKI_REPO" "$WORK/wiki" "$PUSH_TOKEN_FILE"
  sync_repo "$PLATFORM_REPO" "$WORK/platform" "$GIT_TOKEN_FILE"
  assemble; render_diagrams "$WORK/docs-src"
  mkdir -p "$WORK/wiki/assets/diagrams"
  (cd "$WORK/docs-src/assets/diagrams" && find . -name '*.svg' -not -path './auto/*' -print0 | xargs -0 -I{} cp --parents {} "$WORK/wiki/assets/diagrams/")
  git -C "$WORK/wiki" add assets/diagrams
  if git -C "$WORK/wiki" diff --cached --quiet; then echo "no change"; return 0; fi
  git -C "$WORK/wiki" -c user.name="docs-site bot" -c user.email="docs-site@gedicke.dev" commit -q -m "docs-site: render diagrams"
  GIT_ASKPASS="$(askpass "$PUSH_TOKEN_FILE")" git -C "$WORK/wiki" push -q origin "HEAD:$BRANCH" && echo pushed
}

if [ "$MODE" = push ]; then build_push; exit $?; fi
while true; do
  build_serve || echo "build failed (kept the previous sites)"
  [ -n "${ONCE:-}" ] && exit 0
  sleep "$INTERVAL"
done
