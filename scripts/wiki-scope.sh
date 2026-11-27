#!/usr/bin/env bash
# Spawn (or revoke) a scoped, expiring WRITE credential for the Wiki.js MCP: read everything, write only below a path prefix.
#
#   wiki-scope.sh <scope> <path-prefix> [--ttl 30d] [--apply]     dry-run by default
#   wiki-scope.sh <scope> <path-prefix> --revoke [--apply]        delete token, bot user (deactivate if it authored pages), group, OpenBao entry
#   wiki-scope.sh --selftest
#
# Creates: group "AI docs <scope>" (permission use:mcp; page rules: read all + write only on <path-prefix>), bot user
# wiki-<scope>-bot@$BOT_DOMAIN, personal token "gateway-wiki-<scope>" (scopes mcp:write, pages:write, comments:write,
# navigation:read, glossary:read) with expiry -> OpenBao secret/cluster/mcp/wiki-<scope> (token, bot-password).
# Then prints the gateway target + ExternalSecret to add to apps/mcp-gateway (via PR).
#
# --ttl must be one of the lifetimes Wiki.js offers: 7d 30d 90d 180d 1y 3y (default 30d).
# Page rule match is SUBTREE (the prefix and everything under it; "platform" does not match "platform-old").
# Set WIKI_RULE_MATCH=START for the plan's plain prefix match.
# Writes are attributed to the bot user; put the triggering person/session in the page description.
# TODO(verify, W2): page rules of the bot's groups also bind MCP/API tokens (write outside the prefix must fail).
#
# Env: same WIKI_URL / WIKI_ADMIN_EMAIL / WIKI_ADMIN_PASSWORD_FILE / BOT_DOMAIN / BAO_ADDR as wiki-bootstrap.sh.
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=wiki-lib.sh
. ./wiki-lib.sh

SCOPE=""; PREFIX=""; TTL=30d; REVOKE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1;; --revoke) REVOKE=1;; --ttl) TTL="${2:?--ttl needs a value}"; shift;;
    --selftest) exec bash ./wiki-selftest.sh scope;;
    -h|--help) sed -n '2,20p' "$0"; exit 0;;
    -*) die "unknown flag $1";;
    *) if [ -z "$SCOPE" ]; then SCOPE="$1"; elif [ -z "$PREFIX" ]; then PREFIX="$1"; else die "too many arguments"; fi;;
  esac
  shift
done
[ -n "$SCOPE" ] && [ -n "$PREFIX" ] || die "usage: wiki-scope.sh <scope> <path-prefix> [--ttl 30d] [--revoke] [--apply]"
[[ "$SCOPE" =~ ^[a-z][a-z0-9-]{1,30}$ ]] || die "scope must match ^[a-z][a-z0-9-]{1,30}\$"
[[ "$PREFIX" =~ ^[a-z0-9][a-z0-9/_-]*[a-z0-9_]$ ]] || die "path prefix must be lowercase, no leading/trailing slash (e.g. platform or platform/infra)"
case "$TTL" in 7d|30d|90d|180d|1y|3y) ;; *) die "--ttl must be one of 7d 30d 90d 180d 1y 3y";; esac
need jq; need curl; need openssl; need shasum

BOT_DOMAIN="${BOT_DOMAIN:-gedicke.dev}"
GROUP="AI docs $SCOPE"; BOT_EMAIL="wiki-$SCOPE-bot@$BOT_DOMAIN"; TOKEN_NAME="gateway-wiki-$SCOPE"
BAO_PATH="cluster/mcp/wiki-$SCOPE"; MATCH="${WIKI_RULE_MATCH:-SUBTREE}"
WRITE_SCOPES='["mcp:write","pages:write","comments:write","navigation:read","glossary:read"]'
R_READ='["read:pages","read:source","read:history","read:assets","read:comments","read:glossary"]'
R_WRITE='["write:pages","write:tags","write:assets","write:comments"]'
secret_file "${WIKI_ADMIN_PASSWORD_FILE:-}" WIKI_ADMIN_PASSWORD_FILE
[ "$APPLY" = 1 ] || log "DRY-RUN (reads only). Re-run with --apply to execute."

wiki_site_id; wiki_local_strategy
wiki_login "$WORK/jar" "${WIKI_ADMIN_EMAIL:-wiki-admin@gedicke.dev}" "$WIKI_ADMIN_PASSWORD_FILE"

if [ "$REVOKE" = 1 ]; then
  uid="$(user_id "$BOT_EMAIL")"
  if [ -n "$uid" ]; then
    api_ok GET "/users/$uid/tokens"
    for t in $(jq -r --arg n "$TOKEN_NAME" '.[]|select(.name==$n)|.id' "$API_BODY"); do
      api_mut "delete token $TOKEN_NAME ($t)" DELETE "/users/$uid/tokens/$t"
    done
    if [ "$APPLY" = 1 ]; then
      CHANGES=$((CHANGES + 1)); api DELETE "/users/$uid"
      case "$API_CODE" in
        2*) log "apply: deleted bot user $BOT_EMAIL";;
        409) log "bot authored pages and cannot be deleted; deactivating"; api_ok PUT "/users/$uid" '{"isActive":false}';;
        *) die "delete user: HTTP $API_CODE";;
      esac
    else CHANGES=$((CHANGES + 1)); log "WOULD: delete bot user $BOT_EMAIL (deactivate if it authored pages)"; fi
  else log "ok: no bot user $BOT_EMAIL"; fi
  gid="$(group_id "$GROUP")"
  if [ -n "$gid" ]; then api_mut "delete group '$GROUP'" DELETE "/groups/$gid"; else log "ok: no group '$GROUP'"; fi
  if bao_has "$BAO_PATH" token; then step "delete OpenBao secret/$BAO_PATH" "$BAO" kv metadata delete -mount=secret "$BAO_PATH"; else log "ok: no OpenBao secret/$BAO_PATH"; fi
  log "done. Remove target wiki-$SCOPE and ExternalSecret wiki-$SCOPE-mcp-token from apps/mcp-gateway too. changes: $CHANGES"
  exit 0
fi

ensure_group "$GROUP" '["use:mcp"]' "[$(mkrule "Read all pages" "$R_READ" START ""),$(mkrule "Write under $PREFIX" "$R_WRITE" "$MATCH" "$PREFIX")]"
ensure_bot "$BOT_EMAIL" "AI docs $SCOPE (gateway)" "$GROUP_ID" "$BAO_PATH"
state=none; [ "${BOT_NEW:-0}" = 0 ] && state="$(token_state "$BOT_ID" "$TOKEN_NAME")"
if [ "$state" = valid ] && bao_has "$BAO_PATH" token; then
  log "ok: token $TOKEN_NAME is valid and stored; to renew, run --revoke then again"
elif [ "$APPLY" = 1 ]; then
  if [ "$state" = valid ]; then # Wiki.js has a token OpenBao lost: replace it
    api_ok GET "/users/$BOT_ID/tokens"; for t in $(jq -r --arg n "$TOKEN_NAME" '.[]|select(.name==$n)|.id' "$API_BODY"); do api_ok DELETE "/users/$BOT_ID/tokens/$t"; done
  fi
  CHANGES=$((CHANGES + 1)); log "apply: mint token $TOKEN_NAME ($TTL) and store in OpenBao secret/$BAO_PATH"
  wiki_login "$WORK/botjar" "$BOT_EMAIL" "$BOT_PWFILE"
  mint_token "$WORK/botjar" "$TOKEN_NAME" "$TTL" "$WRITE_SCOPES"
  bao_put "$BAO_PATH" "token=$WORK/token" "bot-password=$BOT_PWFILE"
else
  CHANGES=$((CHANGES + 1)); log "WOULD: mint token $TOKEN_NAME ($TTL), store in OpenBao secret/$BAO_PATH"
fi

cat <<YAML

# ---- add to apps/mcp-gateway/gateway.yaml (targets list) ----
      - name: wiki-$SCOPE
        condition: '"mcp.wiki.write" in jwt.roles || "mcp.admin" in jwt.roles'
        static:
          host: wiki.docs.svc.cluster.local
          port: 80
          path: /_mcp
          protocol: StreamableHTTP
          policies:
            auth:
              secretRef:
                name: wiki-$SCOPE-mcp-token
                key: token
# ---- add to apps/mcp-gateway/secrets.yaml ----
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata: {name: wiki-$SCOPE-mcp-token, namespace: mcp}
spec:
  refreshInterval: 1h
  secretStoreRef: {kind: ClusterSecretStore, name: openbao}
  target: {name: wiki-$SCOPE-mcp-token}
  data:
    - {secretKey: token, remoteRef: {key: $BAO_PATH, property: token}}
YAML
log "done. changes: $CHANGES$([ "$APPLY" = 1 ] || echo ' (dry-run, nothing written)')"
