#!/bin/sh
# Lint for the wiki content repo: every ```kroki fence (Wiki.js 3 syntax) must be introduced by
#   ::block-kroki{type="d2" server="https://kroki.gedicke.dev"}
# on the previous non-blank line. A block without our server= sends the diagram source to the public kroki.io.
# Usage: lint-wiki-kroki.sh <path to a wiki checkout>   (POSIX sh: also runs in the docs-site builder image)
# Self-check: lint-wiki-kroki.sh --selftest
set -eu
SERVER='https://kroki.gedicke.dev'

if [ "${1:-}" = --selftest ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  printf '::block-kroki{type="d2" server="%s"}\n\n```kroki\na->b\n```\n' "$SERVER" > "$t/good.md"
  sh "$0" "$t" >/dev/null || { echo "selftest: good block rejected" >&2; exit 1; }
  printf '::block-kroki{type="d2"}\n```kroki\na->b\n```\n' > "$t/bad.md"
  ! sh "$0" "$t" >/dev/null 2>&1 || { echo "selftest: block without server accepted" >&2; exit 1; }
  printf '::block-kroki{type="d2" server="https://kroki.io"}\n```kroki\na\n```\n' > "$t/bad.md"
  ! sh "$0" "$t" >/dev/null 2>&1 || { echo "selftest: kroki.io accepted" >&2; exit 1; }
  printf '```kroki\na\n```\n' > "$t/bad.md"
  ! sh "$0" "$t" >/dev/null 2>&1 || { echo "selftest: bare fence accepted" >&2; exit 1; }
  echo "selftest ok"; exit 0
fi

[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: $0 <wiki checkout dir>" >&2; exit 2; }
bad=0
# find errors must not be swallowed: list first, then loop
list=$(mktemp); trap 'rm -f "$list"' EXIT
find "$1" -name .git -prune -o -name '*.md' -type f -print > "$list"
while IFS= read -r f; do
  awk -v srv="$SERVER" -v file="$f" '
    /^[[:space:]]*```kroki/ {
      if (index(prev, "::block-kroki") != 1 || index(prev, "server=\"" srv "\"") == 0 && index(prev, "server=\"" srv "/\"") == 0) {
        printf "FAIL: %s:%d: ```kroki block without server=\"%s\" (would use public kroki.io)\n", file, NR, srv > "/dev/stderr"; bad = 1 }
    }
    /[^[:space:]]/ { prev = $0 }
    END { exit bad }' "$f" || bad=1
done < "$list"
[ "$bad" = 0 ] && echo "kroki lint ok"
exit "$bad"
