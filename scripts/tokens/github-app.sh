#!/usr/bin/env bash
# Mint a short-lived GitHub App installation token on demand (nothing is stored). Dry-run by default.
#   scripts/tokens/github-app.sh <repo>[,<repo>...] [permission=level ...] [--apply]
# Example: github-app.sh Test-KiCAD contents=read pull_requests=write --apply | gh auth login --with-token
# Needs the app's private key in KEY_FILE (default ~/.config/github-app-k3s-pcb.pem, mode 600). APP_ID/ORG default to k3s-pcb.
# With --apply the token goes to stdout only (refused on a terminal), valid 1 h, limited to the listed repos and permissions.
set -euo pipefail
APP_ID=${APP_ID:-5909074}; ORG=${ORG:-KiCadAIPlayground}; KEY_FILE=${KEY_FILE:-$HOME/.config/github-app-k3s-pcb.pem}
repos=${1:?usage: github-app.sh <repo>[,<repo>] [permission=level ...] [--apply]}; shift
apply=0; perms=()
for a in "$@"; do case $a in --apply) apply=1 ;; *=*) perms+=("$a") ;; *) echo "bad arg $a" >&2; exit 2 ;; esac; done
[ ${#perms[@]} -gt 0 ] || perms=(contents=read pull_requests=write)
body=$(jq -nc --arg r "$repos" '{repositories: ($r | split(","))}' | jq -c --argjson p "$(printf '%s\n' "${perms[@]}" | jq -R 'split("=") | {(.[0]): .[1]}' | jq -sc add)" '. + {permissions: $p}')
echo "POST /app/installations/<id of $ORG>/access_tokens  $body" >&2
if [ $apply = 0 ]; then echo "dry-run: nothing minted, rerun with --apply (stdout must be a pipe)" >&2; exit 0; fi
[ -t 1 ] && { echo "refusing to print the token on a terminal: pipe it" >&2; exit 1; }
b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
unsigned=$(printf '{"alg":"RS256","typ":"JWT"}' | b64).$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$APP_ID" | b64)
jwt=$unsigned.$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$KEY_FILE" | b64)
gh_api() { printf 'header = "Authorization: Bearer %s"\n' "$jwt" | curl -fsS -K - -H 'Accept: application/vnd.github+json' "$@"; }
[ -n "$body" ] && jq -e . <<<"$body" >/dev/null || { echo "empty or invalid request body, aborting" >&2; exit 1; }
id=$(gh_api "https://api.github.com/orgs/$ORG/installation" | jq -er .id)
gh_api -X POST --data-binary "$body" "https://api.github.com/app/installations/$id/access_tokens" | jq -er .token
