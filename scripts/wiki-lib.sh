# shellcheck shell=bash
# Shared helpers for scripts/wiki-bootstrap.sh and scripts/wiki-scope.sh (sourced, not executed).
#
# Wiki.js 3 REST API facts (verified in requarks/wiki branch `scarlett`, backend/api/*.ts):
#   - API prefix /_api, cookie session login: PUT /_api/sites/{siteId}/auth/login {strategyId,username,password}
#   - admin routes (groups, users, system, authentication, storage, sites) need a SESSION (cookie jar);
#     personal tokens never reach them; personal tokens are created by the bot user itself
#     (POST /_api/users/profile/tokens needs a session of that user).
#   - secrets never go into argv: JSON bodies are built by jq from --rawfile and piped to curl on stdin.

APPLY=0
CHANGES=0
WIKI_URL="${WIKI_URL:-http://localhost:3080}"
CURL="${CURL:-curl}"
BAO="${BAO:-bao}"
WORK="$(mktemp -d)"
chmod 700 "$WORK"
trap 'rm -rf "${WORK:?}"' EXIT

log() { printf '%s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "missing tool: $1"; }

# mutating step: prints in dry-run, runs in --apply. Usage: step "text" cmd args...
step() {
  local text="$1"; shift
  CHANGES=$((CHANGES + 1))
  if [ "$APPLY" = 1 ]; then log "apply: $text"; "$@"; else log "WOULD: $text"; fi
}

# a file holding a secret must exist and be mode 600 (or 400)
secret_file() {
  local f="$1" what="$2" mode
  [ -f "$f" ] || die "$what: file not found: $f"
  mode="$(stat -c '%a' "$f" 2>/dev/null || stat -f '%Lp' "$f")"
  case "$mode" in 600|400) ;; *) die "$what: $f must be mode 600 (is $mode)";; esac
}

# api METHOD PATH [JSON]  -> sets API_CODE and API_BODY (file $WORK/body). The body is piped on stdin.
api() {
  local method="$1" path="$2" json="${3:-}"
  local args=(-sS -o "$WORK/body" -w '%{http_code}' -X "$method" -b "${JAR:-$WORK/jar}" -c "${JAR:-$WORK/jar}" -H 'Content-Type: application/json')
  if [ -n "$json" ]; then
    API_CODE="$(printf '%s' "$json" | "$CURL" "${args[@]}" --data-binary @- "$WIKI_URL/_api$path")" || die "curl failed: $method $path"
  else
    API_CODE="$("$CURL" "${args[@]}" "$WIKI_URL/_api$path")" || die "curl failed: $method $path"
  fi
  API_BODY="$WORK/body"
}
# like api, but fail on a non-2xx answer; only status and server message are printed (never the request)
api_ok() {
  api "$@"
  case "$API_CODE" in 2*) ;; *) die "$1 $2 -> HTTP $API_CODE: $(jq -r '.message // .error // empty' "$API_BODY" 2>/dev/null | head -c 300)";; esac
}
# api_mut: mutating call, dry-run aware. Prints WOULD in dry-run.
api_mut() {
  local text="$1"; shift
  CHANGES=$((CHANGES + 1))
  if [ "$APPLY" = 1 ]; then log "apply: $text"; api_ok "$@"; else log "WOULD: $text"; API_CODE=000; : > "$WORK/body"; fi
}
jqb() { jq -r "$@" "$API_BODY"; }

# site id, local strategy id, admin login (cookie jar $WORK/jar)
wiki_site_id() {
  api_ok GET /sites/current
  SITE_ID="$(jqb '.id')"
  [ -n "$SITE_ID" ] && [ "$SITE_ID" != null ] || die "cannot determine the site id"
}
wiki_local_strategy() {
  api_ok GET "/sites/$SITE_ID/auth/strategies"
  LOCAL_STRATEGY="$(jqb '[.[]|select(.activeStrategy.strategy.key=="local")][0].id // empty')"
  [ -n "$LOCAL_STRATEGY" ] || die "no local auth strategy found"
}
# wiki_login JARFILE EMAIL PASSWORD_FILE
wiki_login() {
  local jar="$1" email="$2" pwfile="$3" body
  body="$(jq -n --arg s "$LOCAL_STRATEGY" --arg u "$email" --rawfile p "$pwfile" '{strategyId:$s,username:$u,password:($p|rtrimstr("\n"))}')"
  JAR="$jar" api PUT "/sites/$SITE_ID/auth/login" "$body"
  [ "$API_CODE" = 200 ] && [ "$(jqb '.authenticated // false')" = true ] || die "login as $email failed (HTTP $API_CODE: $(jqb '.message // empty'))"
}

# deterministic uuid-shaped id, so group rules compare equal between runs
rule_id() { printf '%s' "$1" | shasum -a 256 | cut -c1-32 | sed 's/\(........\)\(....\)\(....\)\(....\)\(............\)/\1-\2-\3-\4-\5/'; }

# lookups -> echo id or empty
group_id() { api_ok GET /groups; jq -r --arg n "$1" '[.[]|select(.name==$n)][0].id // empty' "$API_BODY"; }
user_id() { api_ok GET "/users?limit=100&filter=$(jq -rn --arg e "$1" '$e|@uri')"; jq -r --arg e "$1" '[.users[]|select(.email==($e|ascii_downcase))][0].id // empty' "$API_BODY"; }

# ensure_group NAME PERMISSIONS_JSON RULES_JSON  -> GROUP_ID (created if missing, updated on drift)
ensure_group() {
  local name="$1" perms="$2" rules="$3" id cur
  id="$(group_id "$name")"
  if [ -z "$id" ]; then
    api_mut "create group '$name'" POST /groups "$(jq -n --arg n "$name" '{name:$n}')"
    id="$(jqb '.id // empty')"; id="${id:-<new-group>}"
  fi
  GROUP_ID="$id"
  if [ "$id" != "<new-group>" ]; then
    api_ok GET "/groups/$id"
    local want; cur="$(jq -c '{permissions:(.permissions|sort),rules:[.rules[]|{id,name,roles:(.roles|sort),match,mode,path}]}' "$API_BODY")"
    want="$(jq -nc --argjson p "$perms" --argjson r "$rules" '{permissions:($p|sort),rules:[$r[]|{id,name,roles:(.roles|sort),match,mode,path}]}')"
    [ "$cur" = "$want" ] && { log "ok: group '$name' up to date"; return; }
  fi
  api_mut "set permissions and page rules of group '$name'" PUT "/groups/$id" "$(jq -nc --argjson p "$perms" --argjson r "$rules" '{permissions:$p,rules:$r}')"
}
# rule NAME ROLES_JSON MATCH PATH -> JSON object
mkrule() { jq -nc --arg id "$(rule_id "$1|$3|$4")" --arg n "$1" --argjson r "$2" --arg m "$3" --arg p "$4" '{id:$id,name:$n,roles:$r,match:$m,mode:"ALLOW",path:$p,tags:[],locales:[],sites:[]}'; }

# ensure_bot EMAIL NAME GROUP_ID BAO_PATH -> BOT_ID, BOT_PWFILE (password: existing from OpenBao, else generated)
ensure_bot() {
  local email="$1" name="$2" gid="$3" path="$4" id
  BOT_PWFILE="$WORK/botpw.$$"; : > "$BOT_PWFILE"; chmod 600 "$BOT_PWFILE"
  id="$(user_id "$email")"
  if [ -z "$id" ]; then
    openssl rand -base64 33 | tr -d '/+=\n' > "$BOT_PWFILE"
    api_mut "create bot user $email" POST /users "$(jq -n --arg n "$name" --arg e "$email" --arg g "$gid" --rawfile p "$BOT_PWFILE" '{name:$n,email:$e,password:($p|rtrimstr("\n")),groups:[$g],mustChangePassword:false}')"
    id="$(jqb '.id // empty')"; id="${id:-<new-user>}"
    BOT_NEW=1
  else
    BOT_NEW=0
    api_ok GET "/users/$id"
    if ! jq -e --arg g "$gid" '(.groups // []) | map(.id // .) | index($g)' "$API_BODY" >/dev/null 2>&1; then
      # GET /users/{id} lists groups as objects with id; a repeated membership POST answering 409 is tolerated
      api POST "/groups/$gid/users/$id"
      case "$API_CODE" in 2*|409) ;; *) die "add bot to group: HTTP $API_CODE";; esac
    fi
    # existing bot: its password is only in OpenBao
    if [ "$APPLY" = 1 ]; then
      "$BAO" kv get -mount=secret -field=bot-password "$path" > "$BOT_PWFILE" 2>/dev/null || die "bot $email exists but its password is not readable from OpenBao $path (use --rotate)"
    fi
  fi
  BOT_ID="$id"
}

# mint_token JARFILE NAME EXPIRATION SCOPES_JSON  -> token in $WORK/token (mode 600); needs bot login done
mint_token() {
  local jar="$1" name="$2" exp="$3" scopes="$4"
  JAR="$jar" api_ok POST /users/profile/tokens "$(jq -nc --arg n "$name" --arg e "$exp" --argjson s "$scopes" '{name:$n,expiration:$e,scopes:$s}')"
  : > "$WORK/token"; chmod 600 "$WORK/token"
  jq -j '.token' "$API_BODY" > "$WORK/token"
  [ -s "$WORK/token" ] || die "token response had no token"
}

# bao_put PATH key=file ...   (values come from files; never argv)
bao_put() { local p="$1"; shift; local a=(); for kv in "$@"; do a+=("${kv%%=*}=@${kv#*=}"); done; "$BAO" kv put -mount=secret "$p" "${a[@]}" >/dev/null; }
bao_has() { "$BAO" kv get -mount=secret -field="$2" "$1" >/dev/null 2>&1; }

# token_state USER_ID NAME -> "none" | "valid" (an unexpired, still verifiable token with that name exists)
# fields per GET /users/{userId}/tokens (schema PersonalToken): id, name, expiration, isInvalidated
token_state() {
  api_ok GET "/users/$1/tokens"
  jq -r --arg n "$2" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '[.[]|select(.name==$n and ((.isInvalidated // false)|not) and (.expiration > $now))]|if length>0 then "valid" else "none" end' "$API_BODY"
}
