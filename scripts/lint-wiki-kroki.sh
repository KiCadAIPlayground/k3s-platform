#!/bin/sh
# Lint for the wiki content repo: every kroki fence (Wiki.js 3 syntax) must be introduced by
#   ::block-kroki{type="d2" server="https://kroki.gedicke.dev"}
# on the previous non-blank line, with exactly one server= whose value is exactly that URL. A block without it sends the
# diagram source to the public kroki.io. Fences ``` and ~~~, language case-insensitive; files *.md *.MD *.markdown (any case).
# Usage: lint-wiki-kroki.sh <path to a wiki checkout>   (POSIX sh + awk: also runs in the docs-site builder image)
# Self-check: lint-wiki-kroki.sh --selftest
set -eu
SERVER='https://kroki.gedicke.dev'

if [ "${1:-}" = --selftest ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  B="::block-kroki{type=\"d2\" server=\"$SERVER\"}"
  expect() { # ok|bad name file-content
    printf '%s\n' "$3" > "$t/x.md"
    if sh "$0" "$t" >/dev/null 2>&1; then r=ok; else r=bad; fi
    [ "$r" = "$1" ] || { echo "selftest FAIL: $2 (expected $1)" >&2; exit 1; }
  }
  expect ok  "good" "$B

\`\`\`kroki
a->b
\`\`\`"
  expect ok  "good tilde, upper-case lang" "$B
~~~KROKI
a
~~~"
  expect bad "no server" '::block-kroki{type="d2"}
```kroki
a
```'
  expect bad "kroki.io" '::block-kroki{type="d2" server="https://kroki.io"}
```kroki
a
```'
  expect bad "bare fence" '```kroki
a
```'
  expect ok  "mixed-case lang with good block" "$B
\`\`\`Kroki
a
\`\`\`"
  expect bad "dot not literal" '::block-kroki{type="d2" server="https://kroki-gedicke.dev"}
```kroki
a
```'
  expect bad "bare tilde fence" '~~~kroki
a
~~~'
  expect bad "two servers" '::block-kroki{type="d2" server="https://kroki.gedicke.dev" server="https://kroki.io"}
```kroki
a
```'
  expect bad "prefix lookalike" '::block-kroki{type="d2" server="https://kroki.gedicke.dev.evil.com"}
```kroki
a
```'
  expect bad "path suffix" '::block-kroki{type="d2" server="https://kroki.gedicke.dev/x"}
```kroki
a
```'
  rm "$t/x.md"
  printf '```KROKI\na\n```\n' > "$t/UP.MD"
  ! sh "$0" "$t" >/dev/null 2>&1 || { echo "selftest FAIL: .MD not scanned" >&2; exit 1; }
  mv "$t/UP.MD" "$t/y.markdown"
  ! sh "$0" "$t" >/dev/null 2>&1 || { echo "selftest FAIL: .markdown not scanned" >&2; exit 1; }
  echo "selftest ok"; exit 0
fi

[ $# -eq 1 ] && [ -d "$1" ] || { echo "usage: $0 <wiki checkout dir>" >&2; exit 2; }
bad=0
# find errors must not be swallowed: list first, then loop
list=$(mktemp); trap 'rm -f "$list"' EXIT
find "$1" -name .git -prune -o -type f \( -iname '*.md' -o -iname '*.markdown' \) -print > "$list"
while IFS= read -r f; do
  awk -v srv="$SERVER" -v file="$f" '
    BEGIN { re = srv; gsub(/\./, "\\.", re); ok = "^::block-kroki\\{[^}]*[ ]server=\"" re "\"[^}]*\\}[ \t]*$" }
    { low = tolower($0) }
    low ~ /^[ \t]*(```|~~~)[ \t]*kroki/ {
      n = gsub(/server=/, "&", prev)
      if (prev !~ ok || n != 1 || prev ~ /::block-kroki.*::block-kroki/) {
        printf "FAIL: %s:%d: kroki fence without exactly one server=\"%s\" (would use public kroki.io)\n", file, NR, srv > "/dev/stderr"; bad = 1 }
    }
    /[^[:space:]]/ { prev = $0 }
    END { exit bad }' "$f" || bad=1
done < "$list"
[ "$bad" = 0 ] && echo "kroki lint ok"
exit "$bad"
