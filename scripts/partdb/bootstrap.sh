#!/usr/bin/env bash
# Part-DB bootstrap after a fresh install (Part-DB has no console command for users or API tokens):
#   1. permissions.php: groups admins/users get api.access_api + api.use_mcp, user kicad api.access_api
#   2. bots.php: users mcp-bot (group users, token level EDIT) and kicad (group readonly, READ_ONLY), one new token each
# Tokens go straight from the pod into OpenBao (cluster/mcp/partdb, cluster/kicad/partdb); nothing is printed.
# Each run mints NEW tokens (old ones stay valid until they expire after 1 year; revoke them in Part-DB if needed).
# Needs: KUBECONFIG, BAO_ADDR + a token that may write those paths.
set -euo pipefail
cd "$(dirname "$0")"
run() { kubectl -n partdb exec -i partdb-0 -c part-db -- sh -c 'cat > /tmp/s.php && su www-data -s /bin/sh -c "php /tmp/s.php"; rc=$?; rm -f /tmp/s.php; exit $rc' < "$1"; }
umask 077; out=$(mktemp); trap 'rm -f "$out"' EXIT
run bots.php > "$out"          # users first: permissions.php touches user kicad
run permissions.php >/dev/null
jq -e '.["mcp-bot"] and .kicad' "$out" >/dev/null || { echo "bots.php returned no tokens" >&2; exit 1; }
jq '{token: .["mcp-bot"]}' "$out" | bao kv put -mount=secret cluster/mcp/partdb - >/dev/null
jq '{token: .kicad}' "$out" | bao kv put -mount=secret cluster/kicad/partdb - >/dev/null
echo "tokens written to OpenBao cluster/mcp/partdb and cluster/kicad/partdb; force-sync the ExternalSecrets or wait 1h"
