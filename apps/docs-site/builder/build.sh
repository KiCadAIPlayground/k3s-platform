#!/bin/sh
# docs-site builder loop: clone wiki repo + architecture model, render diagrams, build MkDocs, publish atomically to $SITE_DIR.
# Env: WIKI_REPO PLATFORM_REPO (https URLs), BRANCH (main), INTERVAL (seconds, 300), ONCE=1 (single run),
#      SITE_DIR (/site), WORK (/work), MKDOCS_CONFIG (/config/mkdocs.yml), GIT_TOKEN_FILE (/secrets/token, read-only),
#      PUSH_TOKEN_FILE (/secrets/push-token, optional: commit rendered diagram SVGs back to the wiki repo)
# The token is read by a GIT_ASKPASS helper from a file: never in argv, never in the URL.
set -eu
WIKI_REPO="${WIKI_REPO:-https://github.com/KiCadAIPlayground/wiki.git}"
PLATFORM_REPO="${PLATFORM_REPO:-https://github.com/KiCadAIPlayground/k3s-platform.git}"
BRANCH="${BRANCH:-main}"; INTERVAL="${INTERVAL:-300}"; SITE_DIR="${SITE_DIR:-/site}"; WORK="${WORK:-/work}"
MKDOCS_CONFIG="${MKDOCS_CONFIG:-/config/mkdocs.yml}"
GIT_TOKEN_FILE="${GIT_TOKEN_FILE:-/secrets/token}"; PUSH_TOKEN_FILE="${PUSH_TOKEN_FILE:-/secrets/push-token}"
export NO_MKDOCS_2_WARNING=1 GIT_TERMINAL_PROMPT=0 GIT_CONFIG_GLOBAL="$WORK/.gitconfig"
mkdir -p "$WORK" "$SITE_DIR"

askpass() { # $1 = token file -> helper script path
  f="$WORK/askpass-$(basename "$1").sh"
  printf '#!/bin/sh\ncase "$1" in Username*) echo x-access-token;; *) cat "%s";; esac\n' "$1" > "$f"; chmod 700 "$f"; echo "$f"
}
sync_repo() { # url dir tokenfile
  if [ -d "$2/.git" ]; then GIT_ASKPASS="$(askpass "$3")" git -C "$2" fetch --depth 1 -q origin "$BRANCH" && git -C "$2" reset -q --hard FETCH_HEAD
  else rm -rf "${2:?}"; GIT_ASKPASS="$(askpass "$3")" git clone --depth 1 -q -b "$BRANCH" "$1" "$2"; fi
}

build_once() {
  sync_repo "$WIKI_REPO" "$WORK/wiki" "$GIT_TOKEN_FILE"
  sync_repo "$PLATFORM_REPO" "$WORK/platform" "$GIT_TOKEN_FILE"
  rev="$(git -C "$WORK/wiki" rev-parse --short HEAD)-$(git -C "$WORK/platform" rev-parse --short HEAD)"
  if [ -f "$WORK/last-rev" ] && [ "$(cat "$WORK/last-rev")" = "$rev" ] && [ -z "${FORCE:-}" ]; then echo "up to date ($rev)"; return 0; fi

  rm -rf "${WORK:?}/docs" "${WORK:?}/site-build" "${WORK:?}/gen"
  mkdir -p "$WORK/docs" "$WORK/gen"
  (cd "$WORK/wiki" && tar --exclude=.git -cf - .) | (cd "$WORK/docs" && tar -xf -)
  cp -a "$WORK/platform/architecture" "$WORK/docs/architecture"
  # Wiki.js names the home page home.md; MkDocs wants index.md
  [ -f "$WORK/docs/index.md" ] || { [ -f "$WORK/docs/home.md" ] && cp "$WORK/docs/home.md" "$WORK/docs/index.md"; } || true

  # 1. D2 sources -> SVG next to the source (these SVGs are what Wiki.js shows)
  find "$WORK/docs/assets/diagrams" -name '*.d2' 2>/dev/null | while read -r f; do
    d2 --layout=elk "$f" "${f%.d2}.svg" >/dev/null 2>&1 || echo "warn: d2 failed for $f"
  done
  # 2. LikeC4 views -> D2 -> SVG in assets/diagrams/architecture/
  mkdir -p "$WORK/docs/assets/diagrams/architecture"
  likec4 gen d2 "$WORK/docs/architecture" -o "$WORK/gen" >/dev/null 2>&1 || echo "warn: likec4 gen d2 failed"
  for f in "$WORK"/gen/*.d2; do
    [ -f "$f" ] || continue
    d2 --layout=elk "$f" "$WORK/docs/assets/diagrams/architecture/$(basename "${f%.d2}").svg" >/dev/null 2>&1 || echo "warn: d2 failed for $f"
  done

  DOCS_DIR="$WORK/docs" mkdocs build -q -f "$MKDOCS_CONFIG" -d "$WORK/site-build" || return 1

  # publish atomically: new directory, flip the `current` symlink, drop old builds
  new="$SITE_DIR/site-$(date +%s)"; cp -a "$WORK/site-build" "$new"
  ln -sfn "$new" "$SITE_DIR/current.tmp" && mv -T "$SITE_DIR/current.tmp" "$SITE_DIR/current"
  for old in "$SITE_DIR"/site-*; do [ "$old" = "$new" ] || rm -rf "$old"; done
  echo "$rev" > "$WORK/last-rev"; echo "published $rev"

  # 3. optional: commit rendered diagram SVGs back into the wiki repo (Wiki.js picks them up via git sync)
  if [ -s "$PUSH_TOKEN_FILE" ]; then
    mkdir -p "$WORK/wiki/assets/diagrams/architecture"
    (cd "$WORK/docs/assets/diagrams" && find . -name '*.svg' -print0 | xargs -0 -I{} cp --parents {} "$WORK/wiki/assets/diagrams/")
    git -C "$WORK/wiki" add assets/diagrams
    if ! git -C "$WORK/wiki" diff --cached --quiet; then
      git -C "$WORK/wiki" -c user.name="docs-site bot" -c user.email="docs-site@gedicke.dev" commit -q -m "docs-site: render diagrams"
      GIT_ASKPASS="$(askpass "$PUSH_TOKEN_FILE")" git -C "$WORK/wiki" push -q origin "HEAD:$BRANCH" || echo "warn: diagram push failed"
      rm -f "$WORK/last-rev"  # next cycle re-syncs and records the new head
    fi
  fi
}

while true; do
  build_once || echo "build failed (kept the previous site)"
  [ -n "${ONCE:-}" ] && exit 0
  sleep "$INTERVAL"
done
