#!/usr/bin/env bash
# OIDC role "claude-operator", cloned from the live "k3s-admins" role (redirect URIs, scopes, claims), with its own
# policy and TTLs. Dry-run by default, --apply writes.
# Login (owner, in a browser): bao login -method=oidc role=claude-operator   (see docs/runbooks/openbao.md)
# Needs BAO_ADDR and an admin token. GROUP_ID may point at a dedicated Entra group instead of the one k3s-admins uses.
set -euo pipefail
apply=0
for a in "$@"; do case $a in --apply) apply=1 ;; *) echo "unknown arg $a" >&2; exit 2 ;; esac; done
live=$(bao read -format=json auth/oidc/role/k3s-admins) || { echo "cannot read auth/oidc/role/k3s-admins" >&2; exit 1; }
body=$(jq -c --arg g "${GROUP_ID:-}" '
  .data
  | {role_type, user_claim, groups_claim, allowed_redirect_uris, oidc_scopes, claim_mappings, bound_claims, bound_audiences, bound_subject}
  | with_entries(select(.value != null and .value != "" and .value != [] and .value != {}))
  | if $g != "" then .bound_claims = {groups: [$g]} else . end
  | . + {policies: ["claude-operator"], token_ttl: "8h", token_max_ttl: "24h"}' <<<"$live")
jq -e '.allowed_redirect_uris and .bound_claims' <<<"$body" >/dev/null || { echo "cloned role lacks redirect URIs or bound_claims" >&2; exit 1; }
echo "bao write auth/oidc/role/claude-operator -  <<< $body"
if [ $apply = 1 ]; then printf '%s' "$body" | bao write auth/oidc/role/claude-operator -; else echo "dry-run: nothing written, rerun with --apply"; fi
