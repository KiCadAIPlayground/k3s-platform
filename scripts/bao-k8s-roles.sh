#!/usr/bin/env bash
# Kubernetes auth roles for the per-namespace SecretStores and the token rotator. Dry-run by default, --apply writes.
# Role eso-<ns> = SA <ns>/eso with policy eso-<ns>; token-rotator = SA token-rotation/token-rotator.
# Run scripts/bao-apply-policies.sh --apply first. Needs BAO_ADDR and an admin token.
set -euo pipefail
apply=0; [ "${1:-}" = "--apply" ] && apply=1
roles=(
  "eso-tunnel cloudflare-tunnel eso eso-tunnel 1h"
  "eso-partdb partdb eso eso-partdb 1h"
  "eso-fleet fleet-local eso eso-fleet 1h"
  "eso-docs docs eso eso-docs 1h"
  "eso-mcp mcp eso eso-mcp 1h"
  "eso-netbox netbox eso eso-netbox 1h"
  "eso-homarr homarr eso eso-homarr 1h"
  "eso-kicad kicad eso eso-kicad 1h"
  "eso-logseq logseq eso eso-logseq 1h"
  "eso-monitoring monitoring eso eso-monitoring 1h"
  "eso-claude-runner claude-runner eso eso-claude-runner 1h"
  "token-rotator token-rotation token-rotator token-rotator 15m"
)
for r in "${roles[@]}"; do
  read -r name ns sa pol ttl <<<"$r"
  cmd=(bao write "auth/kubernetes/role/$name" "bound_service_account_names=$sa" "bound_service_account_namespaces=$ns" "policies=$pol" "ttl=$ttl")
  echo "${cmd[*]}"
  if [ $apply = 1 ]; then "${cmd[@]}" >/dev/null; fi
done
if [ $apply = 0 ]; then echo "dry-run: nothing written, rerun with --apply"; fi
