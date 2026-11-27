#!/usr/bin/env bash
# Configure a fresh Wiki.js 3 through its REST API (reproducible rebuild: settings live in Wiki.js's DB, not in git).
#
#   wiki-bootstrap.sh              dry-run (default): reads the current state, prints what it WOULD change
#   wiki-bootstrap.sh --apply      execute; idempotent, a second run changes nothing
#   wiki-bootstrap.sh --selftest   run against a mocked API (no network, no Wiki.js)
#   flags: --update-secrets  also re-send the Entra client secret and the git credential
#          --rotate          mint a new read-only gateway token even if a valid one exists
#          --import-all      after configuring git storage, run its "importAll" action (first import of an existing repo)
#
# What it sets (everything via PUT/POST on /_api, as a local admin with a cookie session):
#   security.trustProxy, API on, personal tokens allowed, MCP on (assets + destructive tool groups off)
#   groups Admins / Editors / "AI readers" with page rules, Entra ID login (module `entra`) offered on the login screen,
#   git storage target -> KiCadAIPlayground/wiki (two-way, every 5 min), read-only bot user + token (scopes mcp:read,
#   pages:read, navigation:read, glossary:read, comments:read) -> OpenBao secret/cluster/mcp/wiki.
#
# Inputs (env; secrets only as FILE paths with mode 600, values are never printed or put on a command line):
#   WIKI_URL (default http://localhost:3080, i.e. kubectl -n docs port-forward svc/wiki 3080:80)
#   WIKI_ADMIN_EMAIL (default wiki-admin@gedicke.dev), WIKI_ADMIN_PASSWORD_FILE   (local admin; chart secret docs/wikijs-admin)
#   ENTRA_TENANT_ID, ENTRA_CLIENT_ID, ENTRA_CLIENT_SECRET_FILE
#   WIKI_GIT_REPO (default git@github.com:KiCadAIPlayground/wiki.git), WIKI_GIT_BRANCH (main)
#   WIKI_GIT_AUTH=ssh (default; WIKI_GIT_SSH_KEY_FILE = read/write deploy key, unencrypted) | basic (WIKI_GIT_USER, WIKI_GIT_TOKEN_FILE = fine-grained PAT, contents:write on the wiki repo)
#   WIKI_OWNER_EMAILS  comma list; added to the built-in Administrators group and to Admins if the account exists already
#   BOT_DOMAIN (gedicke.dev). OpenBao: BAO_ADDR + a token for `bao` (standard env/login), write access to secret/cluster/mcp/wiki.
#
# Kroki: NOT a Wiki.js setting. In 3.6.1 the server is a prop of each ::block-kroki (browser-side <img>, default https://kroki.io), so there
# is nothing to set or drift-check here; see docs/runbooks/docs-platform.md (Kroki).
# Verified against requarks/wiki tag 3.6.1 (backend/api, backend/modules). Anything not verifiable there is marked TODO(verify).
set -euo pipefail
cd "$(dirname "$0")"
# shellcheck source=wiki-lib.sh
. ./wiki-lib.sh

UPDATE_SECRETS=0; ROTATE=0; IMPORT_ALL=0; SELFTEST=0
for a in "$@"; do
  case "$a" in
    --apply) APPLY=1;; --update-secrets) UPDATE_SECRETS=1;; --rotate) ROTATE=1;; --import-all) IMPORT_ALL=1;;
    --selftest) SELFTEST=1;; -h|--help) sed -n '2,28p' "$0"; exit 0;; *) die "unknown flag $a";;
  esac
done
[ "$SELFTEST" = 1 ] && { exec bash ./wiki-selftest.sh bootstrap; }
need jq; need curl; need openssl; need shasum

ADMIN_EMAIL="${WIKI_ADMIN_EMAIL:-wiki-admin@gedicke.dev}"
GIT_REPO="${WIKI_GIT_REPO:-git@github.com:KiCadAIPlayground/wiki.git}"
GIT_BRANCH="${WIKI_GIT_BRANCH:-main}"
GIT_AUTH="${WIKI_GIT_AUTH:-ssh}"
BOT_DOMAIN="${BOT_DOMAIN:-gedicke.dev}"
BOT_EMAIL="wiki-ai-reader@$BOT_DOMAIN"
BAO_PATH="cluster/mcp/wiki"
READ_SCOPES='["mcp:read","pages:read","navigation:read","glossary:read","comments:read"]'

secret_file "${WIKI_ADMIN_PASSWORD_FILE:-}" WIKI_ADMIN_PASSWORD_FILE
: "${ENTRA_TENANT_ID:?set ENTRA_TENANT_ID}" "${ENTRA_CLIENT_ID:?set ENTRA_CLIENT_ID}"
secret_file "${ENTRA_CLIENT_SECRET_FILE:-}" ENTRA_CLIENT_SECRET_FILE
if [ "$GIT_AUTH" = ssh ]; then secret_file "${WIKI_GIT_SSH_KEY_FILE:-}" WIKI_GIT_SSH_KEY_FILE
else : "${WIKI_GIT_USER:?set WIKI_GIT_USER}"; secret_file "${WIKI_GIT_TOKEN_FILE:-}" WIKI_GIT_TOKEN_FILE; fi
[ "$APPLY" = 1 ] || log "DRY-RUN (reads only). Re-run with --apply to execute."

wiki_site_id
wiki_local_strategy
wiki_login "$WORK/jar" "$ADMIN_EMAIL" "$WIKI_ADMIN_PASSWORD_FILE"

# ---- 1. instance settings: PUT only when a GET shows drift --------------------------------------------------------
# ensure_setting GET_PATH PUT_PATH JQ_TEST PUT_BODY LABEL
ensure_setting() {
  api_ok GET "$1"
  if jq -e "$3" "$API_BODY" >/dev/null; then log "ok: $5"; else api_mut "$5" PUT "$2" "$4"; fi
}
ensure_setting /system/security /system/security '.trustProxy==true' '{"trustProxy":true}' "security.trustProxy=true (needed, else the OIDC callback URL is http://)"
ensure_setting /system/api /system/api '.isEnabled==true' '{"isEnabled":true}' "API keys enabled"
ensure_setting /authentication/config /authentication/config '.allowPersonalTokens==true' '{"allowPersonalTokens":true}' "personal access tokens allowed"
MCP_WANT='{"isEnabled":true,"allowAnonymous":false,"tools":{"discover":true,"pages":true,"history":true,"glossary":true,"navigation":true,"comments":true,"suggest":true,"edit":true,"assets":false,"destructive":false}}'
ensure_setting /system/mcp /system/mcp ". as \$c | $MCP_WANT | (.isEnabled==\$c.isEnabled) and (.allowAnonymous==\$c.allowAnonymous) and ([.tools|to_entries[]|select(\$c.tools[.key]!=.value)]|length==0)" "$MCP_WANT" "MCP on at /_mcp (tool groups assets + destructive off, anonymous off)"

# ---- 2. groups ---------------------------------------------------------------------------------------------------
R_READ='["read:pages","read:source","read:history","read:assets","read:comments","read:glossary"]'
R_EDIT='["read:pages","read:source","read:history","write:pages","write:tags","read:assets","write:assets","read:comments","write:comments","read:glossary"]'
ensure_group "AI readers" '["use:mcp"]' "[$(mkrule "Read all pages" "$R_READ" START "")]"
READERS_ID="$GROUP_ID"
ensure_group "Editors" '[]' "[$(mkrule "Edit all pages" "$R_EDIT" START "")]"
EDITORS_ID="$GROUP_ID"
# Admins: administer users/groups/storage/sites but NOT manage:system (that stays with the built-in Administrators group).
ensure_group "Admins" '["access:admin","read:users","manage:users","read:groups","manage:groups","manage:sites","manage:storage","manage:theme","read:audit","use:mcp"]' "[$(mkrule "Edit all pages" "$R_EDIT" START ""),$(mkrule "Manage pages" '["manage:pages","delete:pages","manage:assets","manage:comments","manage:navigation","manage:glossary"]' START "")]"
ADMINS_ID="$GROUP_ID"

# ---- 3. Entra ID login (module `entra`, config props tenantId, clientId, clientSecret, emailClaim, ...) -----------
api_ok GET /authentication/strategies
ENTRA_ID="$(jqb '[.[]|select(.module=="entra")][0].id // empty')"
ENTRA_HAS_SECRET="$(jqb '[.[]|select(.module=="entra")][0].config.clientSecret // "" | length>0')"
entra_body() { # $1 = include secret (1/0); registration on so first Entra sign-in creates the account, Editors auto-enrolled
  jq -n --arg t "$ENTRA_TENANT_ID" --arg c "$ENTRA_CLIENT_ID" --arg e "$EDITORS_ID" --argjson sec "$1" --rawfile s "$ENTRA_CLIENT_SECRET_FILE" \
    '{displayName:"Microsoft",isEnabled:true,registration:true,autoEnrollGroups:[$e],
      config:({tenantId:$t,clientId:$c,emailClaim:"email",displayNameClaim:"name",mapGroups:false}
              + (if $sec==1 then {clientSecret:($s|rtrimstr("\n"))} else {} end))}'
}
if [ -z "$ENTRA_ID" ]; then
  api_mut "create Entra ID strategy" POST /authentication/strategies "$(entra_body 1 | jq '. + {module:"entra"}')"
  ENTRA_ID="$(jqb '.id // empty')"; ENTRA_ID="${ENTRA_ID:-<new-strategy>}"
else
  want_sec=0; { [ "$UPDATE_SECRETS" = 1 ] || [ "$ENTRA_HAS_SECRET" != true ]; } && want_sec=1
  drift="$(jq -r --arg t "$ENTRA_TENANT_ID" --arg c "$ENTRA_CLIENT_ID" --arg e "$EDITORS_ID" '[.[]|select(.module=="entra")][0]|((.config.tenantId!=$t) or (.config.clientId!=$c) or (.isEnabled!=true) or (.registration!=true) or (.autoEnrollGroups!=[$e]))' "$API_BODY")"
  if [ "$drift" = true ] || [ "$want_sec" = 1 ]; then api_mut "update Entra ID strategy" PUT "/authentication/strategies/$ENTRA_ID" "$(entra_body "$want_sec")"; else log "ok: Entra strategy up to date"; fi
fi
# offer it on the site's login screen (keep the local strategy visible as break-glass)
api_ok GET "/sites/$SITE_ID/auth/strategies"
if ! jq -e --arg id "$ENTRA_ID" '.[]|select(.id==$id and .isVisible)' "$API_BODY" >/dev/null; then
  list="$(jq -c --arg id "$ENTRA_ID" '[.[]|select(.id!=$id)|{id,order,isVisible}] + [{id:$id,order:1,isVisible:true}]' "$API_BODY")"
  api_mut "show Entra ID on the login screen" PUT "/sites/$SITE_ID" "{\"authStrategies\":$list}"
else log "ok: Entra on login screen"; fi

# ---- 4. git storage -> KiCadAIPlayground/wiki ----------------------------------------------------------------------
# localePrefix=false keeps repo paths free of `en/` (MkDocs reads the same tree), mapReadmeToHome=false: the home page is home.md,
# the docs-site builder copies it to index.md. Both are site-wide storage options (PUT /sites/{id}/storage).
api_ok GET "/sites/$SITE_ID/storage"
GIT_TARGET="$(jqb '[.targets[]|select(.module=="git")][0].id // empty')"
[ -n "$GIT_TARGET" ] || die "no git storage module on this site"
git_body() { # $1 = include credential
  jq -n --arg id "$GIT_TARGET" --arg repo "$GIT_REPO" --arg br "$GIT_BRANCH" --arg auth "$GIT_AUTH" --arg user "${WIKI_GIT_USER:-}" \
        --argjson cred "$1" \
        --rawfile key "${WIKI_GIT_SSH_KEY_FILE:-/dev/null}" --rawfile tok "${WIKI_GIT_TOKEN_FILE:-/dev/null}" \
    '{syncInterval:"5m",localePrefix:false,sitePrefix:false,mapReadmeToHome:false,stripLeadingH1:false,
      targets:[{id:$id,isEnabled:true,
        contentTypes:{activeTypes:["pages","images","documents","others"]},
        config:({authType:$auth,repoUrl:$repo,branch:$br,syncMode:"sync",alwaysUseDefaultAuthor:false,defaultName:"Wiki.js",defaultEmail:"wiki@gedicke.dev"}
          + (if $auth=="ssh" then {sshPrivateKeyMode:"inline"} + (if $cred==1 then {sshPrivateKeyContent:$key} else {} end)
             else {basicUsername:$user} + (if $cred==1 then {basicPassword:($tok|rtrimstr("\n"))} else {} end) end))}]}'
}
cred_field=sshPrivateKeyContent; [ "$GIT_AUTH" = basic ] && cred_field=basicPassword
git_drift="$(jq -r --arg id "$GIT_TARGET" --arg repo "$GIT_REPO" --arg br "$GIT_BRANCH" --arg auth "$GIT_AUTH" --arg f "$cred_field" '
  [.targets[]|select(.id==$id)][0] as $t | ($t.isEnabled!=true) or ($t.config.repoUrl!=$repo) or ($t.config.branch!=$br) or ($t.config.authType!=$auth) or ($t.config.syncMode!="sync")
  or (.localePrefix!=false) or (.sitePrefix!=false) or (.mapReadmeToHome!=false) or (.stripLeadingH1!=false) or (.syncInterval!="5m") or (($t.config[$f] // "")|length==0)' "$API_BODY")"
git_need_cred=0; { [ "$UPDATE_SECRETS" = 1 ] || jq -e --arg id "$GIT_TARGET" --arg f "$cred_field" '[.targets[]|select(.id==$id)][0].config[$f] // "" | length==0' "$API_BODY" >/dev/null; } && git_need_cred=1
if [ "$git_drift" = true ] || [ "$git_need_cred" = 1 ]; then
  api_mut "configure git storage ($GIT_REPO, branch $GIT_BRANCH, two-way, 5m)" PUT "/sites/$SITE_ID/storage" "$(git_body "$git_need_cred")"
else log "ok: git storage up to date"; fi
if [ "$IMPORT_ALL" = 1 ]; then api_mut "git storage: import everything from the repo" POST "/sites/$SITE_ID/storage/targets/$GIT_TARGET/actions/importAll" "{}"; fi # Wiki.js rejects an empty JSON body

# ---- 5. owners into Administrators + Admins ------------------------------------------------------------------------
# the built-in root group is named "Administrators" (backend/models/groups.ts, tag 3.6.1)
ADMINISTRATORS_ID="$(group_id Administrators)"
IFS=',' read -r -a owners <<< "${WIKI_OWNER_EMAILS:-}"
for o in "${owners[@]}"; do
  [ -n "$o" ] || continue
  uid="$(user_id "$o")"
  if [ -z "$uid" ]; then log "note: $o has not signed in yet; re-run after the first Entra login to add them to Admins"; continue; fi
  api_ok GET "/users/$uid"; ugroups="$(jq -c '[.groups[]?|.id]' "$API_BODY")"
  for g in "$ADMINISTRATORS_ID" "$ADMINS_ID"; do
    [ -n "$g" ] || continue
    if jq -e --arg g "$g" 'index($g)' <<<"$ugroups" >/dev/null; then log "ok: $o in group $g"; else api_mut "add $o to group $g" POST "/groups/$g/users/$uid"; fi
  done
done

# ---- 6. read-only bot + token for the gateway target `wiki` -> OpenBao ---------------------------------------------
ensure_bot "$BOT_EMAIL" "AI reader (gateway)" "$READERS_ID" "$BAO_PATH"
state=none; [ "${BOT_NEW:-0}" = 0 ] && state="$(token_state "$BOT_ID" gateway-wiki-ro)"
if [ "$state" = valid ] && bao_has "$BAO_PATH" token && [ "$ROTATE" = 0 ]; then
  log "ok: read-only token exists and is stored in OpenBao secret/$BAO_PATH"
else
  need "$BAO"
  if [ "$APPLY" = 1 ]; then
    CHANGES=$((CHANGES + 1)); log "apply: mint read-only token and store in OpenBao secret/$BAO_PATH"
    wiki_login "$WORK/botjar" "$BOT_EMAIL" "$BOT_PWFILE"
    mint_token "$WORK/botjar" gateway-wiki-ro 1y "$READ_SCOPES"
    bao_put "$BAO_PATH" "token=$WORK/token" "bot-password=$BOT_PWFILE"
  else
    CHANGES=$((CHANGES + 1)); log "WOULD: create bot $BOT_EMAIL (if missing), mint token gateway-wiki-ro (1y, scopes $(jq -r 'join(",")' <<<"$READ_SCOPES")), store in OpenBao secret/$BAO_PATH (token, bot-password)"
  fi
fi
log "done. changes: $CHANGES$([ "$APPLY" = 1 ] || echo ' (dry-run, nothing written)')"
