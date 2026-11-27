#!/usr/bin/env bash
# Sync apps/openbao/policies/*.hcl to OpenBao. Dry-run by default (diff per policy), --apply writes.
# Needs BAO_ADDR (port-forward, see docs/runbooks/openbao.md) and a token that may write sys/policies/acl/*
# (owner's OIDC login, role k3s-admins). No secret values are involved.
set -euo pipefail
cd "$(dirname "$0")/.."
apply=0
for a in "$@"; do case $a in --apply) apply=1 ;; *) echo "unknown arg $a" >&2; exit 2 ;; esac; done
bao token lookup >/dev/null 2>&1 || { echo "not logged in or BAO_ADDR unreachable (bao login -method=oidc)" >&2; exit 1; }
for f in apps/openbao/policies/*.hcl; do
  n=$(basename "$f" .hcl)
  if cur=$(bao policy read "$n" 2>&1); then
    if diff -u <(printf '%s\n' "$cur") "$f" >/dev/null; then echo "== $n: unchanged"; continue; fi
    echo "== $n: changed"; diff -u --label "live:$n" --label "repo:$n" <(printf '%s\n' "$cur") "$f" || true
  elif grep -q -E "No policy named|not found|404" <<<"$cur"; then
    echo "== $n: new"; cat "$f"
  else
    echo "== $n: read failed: $cur" >&2; exit 1
  fi
  if [ $apply = 1 ]; then bao policy write "$n" "$f"; fi
done
if [ $apply = 0 ]; then echo "dry-run: nothing written, rerun with --apply"; fi
