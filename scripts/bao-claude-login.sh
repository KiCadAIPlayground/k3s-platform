#!/usr/bin/env bash
# Log Claude Code into OpenBao as claude-operator via AppRole (no browser). Needs BAO_ADDR (port-forward) and the two
# 600 files written by the owner's one-time setup (docs/runbooks/openbao.md, "claude-operator login"). The token lands in
# ~/.vault-token; nothing is printed. secret_id lives 90 days: after that the owner mints a new one (same runbook).
set -euo pipefail
: "${BAO_ADDR:?export BAO_ADDR=http://localhost:8200 (kubectl -n openbao port-forward svc/openbao 8200:8200)}"
r=~/.config/bao-claude-role-id s=~/.config/bao-claude-secret-id
for f in $r $s; do [ "$(stat -f %Lp "$f" 2>/dev/null || stat -c %a "$f")" = 600 ] || { echo "$f missing or not mode 600" >&2; exit 1; }; done
jq -n --rawfile r $r --rawfile s $s '{role_id: ($r | rtrimstr("\n")), secret_id: ($s | rtrimstr("\n"))}' \
  | bao write -field=token auth/approle/login - | bao login -no-print -
bao token lookup -format=json | jq -r '.data | "logged in: \(.policies | join(",")), ttl \(.ttl)s"'
