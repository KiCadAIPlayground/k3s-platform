#!/usr/bin/env bash
# Assert-based self-test for wiki-bootstrap.sh and wiki-scope.sh against a mocked Wiki.js API + mocked `bao`.
# Run via `wiki-bootstrap.sh --selftest` / `wiki-scope.sh --selftest` (or directly: wiki-selftest.sh [bootstrap|scope|all]).
# The mock mirrors the request/response shapes read from requarks/wiki (3.x); it proves the scripts' logic
# (idempotency, dry-run writes nothing, no secret on a command line), not the live server (see TODO(verify)).
set -euo pipefail
cd "$(dirname "$0")"
MODE="${1:-all}"
T="$(mktemp -d)"; trap 'rm -rf "${T:?}"' EXIT
export MOCK_DIR="$T/mock"; mkdir -p "$MOCK_DIR" "$T/bin"
fails=0
assert() { if eval "$2"; then echo "ok   - $1"; else echo "FAIL - $1"; fails=$((fails+1)); fi; }

# ---------------- mock curl ----------------
cat > "$T/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
S="$MOCK_DIR/state.json"; out=""; method=GET; jar=""; jarw=""; data=0; url=""
printf '%s\n' "$*" >> "$MOCK_DIR/argv.log"
while [ $# -gt 0 ]; do case "$1" in
  -o) out="$2"; shift;; -X) method="$2"; shift;; -b) jar="$2"; shift;; -c) jarw="$2"; shift;;
  --data-binary) data=1; shift;; -w|-H) shift;; -sS) ;; *) url="$1";; esac; shift; done
body=""; [ "$data" = 1 ] && body="$(cat)"
path="${url#*/_api}"; path="${path%%\?*}"; query=""; [[ "$url" == *\?* ]] && query="${url#*\?}"
echo "$method $path" >> "$MOCK_DIR/calls.log"
who=""; [ -s "$jar" ] && who="$(cat "$jar")"
st() { jq "$@" "$S" > "$S.n" && mv "$S.n" "$S"; }
nid() { local n; n="$(jq '.n' "$S")"; st '.n+=1'; printf '00000000-0000-4000-8000-%012d' "$n"; }
mask='(if .config then .config |= with_entries(if (.key|test("clientSecret|sshPrivateKeyContent|basicPassword")) and (.value|length>0) then .value="********" else . end) else . end)'
code=200; resp='{}'
case "$method $path" in
  "GET /sites/current") resp="$(jq -c '.site' "$S")";;
  "GET /sites/SITE/auth/strategies") resp="$(jq -c --argjson cfg "$(jq -c '.site.authStrategies' "$S")" '[.strategies[]|. as $s|($cfg|map(select(.id==$s.id))[0]) as $c|{id:$s.id,order:($c.order//0),isVisible:($c.isVisible//false),activeStrategy:{strategy:{key:$s.module}}}]' "$S")";;
  "PUT /sites/SITE/auth/login")
    u="$(jq -r .username <<<"$body")"; p="$(jq -r .password <<<"$body")"
    if jq -e --arg u "$u" --arg p "$p" '(.users[]|select(.email==$u and .pw==$p))' "$S" >/dev/null; then echo -n "$u" > "$jarw"; resp='{"ok":true,"authenticated":true}'; else code=400; resp='{"message":"ERR_LOGIN_FAILED"}'; fi;;
  "GET /system/security") resp="$(jq -c .settings.security "$S")";;
  "PUT /system/security") st --argjson b "$body" '.settings.security+=$b';;
  "GET /system/api") resp="$(jq -c .settings.api "$S")";;
  "PUT /system/api") st --argjson b "$body" '.settings.api+=$b';;
  "GET /authentication/config") resp="$(jq -c .settings.authcfg "$S")";;
  "PUT /authentication/config") st --argjson b "$body" '.settings.authcfg+=$b';;
  "GET /system/mcp") resp="$(jq -c .settings.mcp "$S")";;
  "PUT /system/mcp") st --argjson b "$body" '.settings.mcp*=$b';;
  "GET /authentication/strategies") resp="$(jq -c "[.strategies[]|$mask]" "$S")";;
  "POST /authentication/strategies") id="$(nid)"; st --argjson b "$body" --arg id "$id" '.strategies+=[$b+{id:$id}]'; resp="{\"ok\":true,\"id\":\"$id\"}";;
  "PUT /authentication/strategies/"*) id="${path##*/}"; st --argjson b "$body" --arg id "$id" '.strategies|=map(if .id==$id then (. * ($b|del(.config))) | .config=((.config//{})+($b.config//{})) else . end)';;
  "PUT /sites/SITE") st --argjson b "$body" '.site*=$b | .site.authStrategies=($b.authStrategies // .site.authStrategies)';;
  "GET /sites/SITE/storage") resp="$(jq -c ".storage|.targets|=map($mask)" "$S")";;
  "PUT /sites/SITE/storage") st --argjson b "$body" '.storage|=(. + ($b|del(.targets))) | .storage.targets|=map(. as $t|($b.targets|map(select(.id==$t.id))[0]) as $p|if $p then ($t + ($p|del(.config))) | .config=(($t.config//{})+($p.config//{})) else $t end)';;
  "POST /sites/SITE/storage/targets/"*) ;;
  "GET /groups") resp="$(jq -c '[.groups[]|{id,name}]' "$S")";;
  "POST /groups") id="$(nid)"; st --argjson b "$body" --arg id "$id" '.groups+=[{id:$id,name:$b.name,permissions:[],rules:[{id:"default",name:"Default Rule",roles:["read:pages"],match:"START",mode:"ALLOW",path:""}]}]'; resp="{\"ok\":true,\"id\":\"$id\"}";;
  "GET /groups/"*) id="${path##*/}"; resp="$(jq -c --arg id "$id" '.groups[]|select(.id==$id)' "$S")";;
  "PUT /groups/"*) id="${path##*/}"; st --argjson b "$body" --arg id "$id" '.groups|=map(if .id==$id then .+$b else . end)';;
  "DELETE /groups/"*) id="${path##*/}"; st --arg id "$id" '.groups|=map(select(.id!=$id))';;
  "POST /groups/"*"/users/"*) g="${path#/groups/}"; g="${g%%/*}"; u="${path##*/}"; st --arg g "$g" --arg u "$u" '.users|=map(if .id==$u then .groups=((.groups+[$g])|unique) else . end)';;
  "GET /users") f="$(sed 's/.*filter=//;s/&.*//' <<<"$query" | sed 's/%40/@/g')"; resp="$(jq -c --arg f "$f" '{users:[.users[]|select(.email==($f|ascii_downcase))|{id,email,name}]}' "$S")";;
  "POST /users") id="$(nid)"; st --argjson b "$body" --arg id "$id" '.users+=[{id:$id,email:($b.email|ascii_downcase),name:$b.name,pw:$b.password,groups:$b.groups,active:true}]'; resp="{\"ok\":true,\"id\":\"$id\"}";;
  "GET /users/"*"/tokens") id="${path#/users/}"; id="${id%%/*}"; resp="$(jq -c --arg id "$id" '[.tokens[]|select(.userId==$id)]' "$S")";;
  "DELETE /users/"*"/tokens/"*) t="${path##*/}"; st --arg t "$t" '.tokens|=map(select(.id!=$t))';;
  "GET /users/"*) id="${path##*/}"; resp="$(jq -c --arg id "$id" '.users[]|select(.id==$id)|.groups|=map({id:.})' "$S")";;
  "PUT /users/"*) id="${path##*/}"; st --argjson b "$body" --arg id "$id" '.users|=map(if .id==$id then .+($b|{active:.isActive}) else . end)';;
  "DELETE /users/"*) id="${path##*/}"; st --arg id "$id" '.users|=map(select(.id!=$id))';;
  "POST /users/profile/tokens")
    id="$(nid)"; tok="mocktoken-$id"
    uid="$(jq -r --arg w "$who" '.users[]|select(.email==$w)|.id' "$S")"
    st --argjson b "$body" --arg id "$id" --arg u "$uid" '.tokens+=[{id:$id,userId:$u,name:$b.name,scopes:$b.scopes,expiration:"2099-01-01T00:00:00Z",isInvalidated:false,ttl:$b.expiration}]'
    echo "$tok" >> "$MOCK_DIR/issued_tokens"; resp="{\"ok\":true,\"id\":\"$id\",\"token\":\"$tok\"}";;
  *) code=404; resp="{\"message\":\"mock: no route $method $path\"}";;
esac
printf '%s' "$resp" > "${out:-/dev/stdout}"; printf '%s' "$code"
MOCK
# the mock's site id (fixed uuid shape, see state below)
sed -i.bak 's#SITE#00000000-0000-4000-8000-0000000000aa#g' "$T/bin/curl"; rm -f "$T/bin/curl.bak"

# ---------------- mock bao (kv put key=@file | kv get -field=K path | kv metadata delete) ----------------
cat > "$T/bin/bao" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
D="$MOCK_DIR/bao"; mkdir -p "$D"; printf '%s\n' "$*" >> "$MOCK_DIR/bao-argv.log"
if [ "$1 $2" = "kv put" ]; then
  shift 3; p="$1"; shift; mkdir -p "$D/$p"
  for kv in "$@"; do k="${kv%%=@*}"; cp "${kv#*=@}" "$D/$p/$k"; done; exit 0
fi
if [ "$1 $2" = "kv get" ]; then
  f="${4#-field=}"; p="$5"; [ -f "$D/$p/$f" ] || exit 2; cat "$D/$p/$f"; exit 0
fi
if [ "$1 $2 $3" = "kv metadata delete" ]; then
  p="$5"; rm -rf "${D:?}/${p:?}"; exit 0
fi
echo "bao mock: unexpected: $*" >&2; exit 9
MOCK
chmod +x "$T/bin/curl" "$T/bin/bao"

new_state() {
  cat > "$MOCK_DIR/state.json" <<'JSON'
{"n":1,"site":{"id":"00000000-0000-4000-8000-0000000000aa","authStrategies":[{"id":"local-1","order":0,"isVisible":true}]},
 "strategies":[{"id":"local-1","module":"local","config":{}}],
 "groups":[{"id":"grp-admins","name":"Administrators","permissions":["manage:system"],"rules":[]}],
 "users":[{"id":"u-admin","email":"wiki-admin@gedicke.dev","name":"admin","pw":"adminpw-SECRET","groups":["grp-admins"]},{"id":"u-owner","email":"owner@gedicke.dev","name":"owner","pw":"x","groups":[]}],
 "tokens":[],
 "settings":{"security":{"trustProxy":false},"api":{"isEnabled":false},"authcfg":{"allowPersonalTokens":false},
   "mcp":{"isEnabled":false,"allowAnonymous":false,"tools":{"discover":true,"pages":true,"history":true,"glossary":true,"navigation":true,"comments":true,"suggest":true,"edit":false,"assets":true,"destructive":true}}},
 "storage":{"localePrefix":true,"syncInterval":"1m","targets":[{"id":"git-1","module":"git","isEnabled":false,"config":{}}]}}
JSON
  : > "$MOCK_DIR/calls.log"; : > "$MOCK_DIR/argv.log"; : > "$MOCK_DIR/bao-argv.log"
  rm -rf "${MOCK_DIR:?}/bao" "${MOCK_DIR:?}/issued_tokens"
}
umask 077
printf 'adminpw-SECRET\n' > "$T/adminpw"; printf 'entra-SECRET-value\n' > "$T/entrasec"; printf -- '-----BEGIN KEY-----\nSSHKEY-SECRET\n' > "$T/sshkey"
export PATH="$T/bin:$PATH" CURL="$T/bin/curl" BAO="$T/bin/bao" WIKI_URL="http://mock" \
  WIKI_ADMIN_PASSWORD_FILE="$T/adminpw" ENTRA_TENANT_ID=00000000-0000-0000-0000-000000000001 ENTRA_CLIENT_ID=00000000-0000-0000-0000-000000000002 \
  ENTRA_CLIENT_SECRET_FILE="$T/entrasec" WIKI_GIT_SSH_KEY_FILE="$T/sshkey" WIKI_OWNER_EMAILS=owner@gedicke.dev
muts() { grep -E '^(POST|PUT|DELETE) ' "$MOCK_DIR/calls.log" | grep -v '/auth/login' | wc -l | tr -d ' '; }

run_bootstrap() {
  echo "# bootstrap"; new_state
  ./wiki-bootstrap.sh > "$T/dry.out" 2>&1 || { cat "$T/dry.out"; fails=$((fails+1)); }
  assert "dry-run performs no mutating API call" "[ \"\$(muts)\" = 0 ]"
  assert "dry-run reports WOULD steps" "grep -q '^WOULD:' '$T/dry.out'"
  assert "dry-run touches no OpenBao" "[ ! -s '$MOCK_DIR/bao-argv.log' ]"
  ./wiki-bootstrap.sh --apply > "$T/apply1.out" 2>&1 || { cat "$T/apply1.out"; fails=$((fails+1)); }
  S="$MOCK_DIR/state.json"
  assert "trustProxy set" "jq -e '.settings.security.trustProxy==true' '$S' >/dev/null"
  assert "MCP on, destructive+assets off" "jq -e '.settings.mcp.isEnabled and (.settings.mcp.tools.destructive|not) and (.settings.mcp.tools.assets|not) and .settings.mcp.tools.edit' '$S' >/dev/null"
  assert "three groups created" "jq -e '[.groups[].name]|contains([\"Admins\",\"Editors\",\"AI readers\"])' '$S' >/dev/null"
  assert "AI readers hold use:mcp and no write role" "jq -e '.groups[]|select(.name==\"AI readers\")|(.permissions==[\"use:mcp\"]) and ([.rules[].roles[]|select(startswith(\"write:\"))]|length==0)' '$S' >/dev/null"
  assert "Entra strategy created and shown on login" "jq -e '(.strategies[]|select(.module==\"entra\")|.id) as \$i|.site.authStrategies|map(select(.id==\$i and .isVisible))|length==1' '$S' >/dev/null"
  assert "git target enabled, repo set, locale prefix off" "jq -e '.storage.localePrefix==false and .storage.targets[0].isEnabled and (.storage.targets[0].config.repoUrl|test(\"KiCadAIPlayground/wiki\"))' '$S' >/dev/null"
  assert "git ssh key sent" "[ \"\$(jq -r '.storage.targets[0].config.sshPrivateKeyContent' '$S')\" != '' ]"
  assert "owner added to Administrators" "jq -e '.users[]|select(.id==\"u-owner\")|.groups|index(\"grp-admins\")' '$S' >/dev/null"
  assert "bot token in OpenBao, read scopes only" "[ -s '$MOCK_DIR/bao/cluster/mcp/wiki/token' ] && jq -e '.tokens[0].scopes|all(endswith(\":read\"))' '$S' >/dev/null"
  assert "no secret on a command line" "! grep -qE 'SECRET|SSHKEY|mocktoken' '$MOCK_DIR/argv.log' '$MOCK_DIR/bao-argv.log'"
  assert "no secret in script output" "! grep -qE 'SECRET|SSHKEY|mocktoken' '$T/apply1.out' '$T/dry.out'"
  : > "$MOCK_DIR/calls.log"
  ./wiki-bootstrap.sh --apply > "$T/apply2.out" 2>&1 || { cat "$T/apply2.out"; fails=$((fails+1)); }
  assert "second --apply is idempotent (0 mutating calls)" "[ \"\$(muts)\" = 0 ]"
  assert "second run reports changes: 0" "grep -q 'changes: 0' '$T/apply2.out'"
}

run_scope() {
  echo "# scope"; new_state
  ./wiki-scope.sh platform platform/infra > "$T/sdry.out" 2>&1 || { cat "$T/sdry.out"; fails=$((fails+1)); }
  assert "scope dry-run mutates nothing" "[ \"\$(muts)\" = 0 ]"
  ./wiki-scope.sh platform platform/infra --ttl 7d --apply > "$T/s1.out" 2>&1 || { cat "$T/s1.out"; fails=$((fails+1)); }
  S="$MOCK_DIR/state.json"
  assert "group 'AI docs platform' writes only under the prefix" "jq -e '.groups[]|select(.name==\"AI docs platform\")|([.rules[]|select(any(.roles[];startswith(\"write:\")))|.path]==[\"platform/infra\"])' '$S' >/dev/null"
  assert "token has write scopes and 7d expiry" "jq -e '.tokens[0]|.ttl==\"7d\" and (.scopes|index(\"pages:write\"))' '$S' >/dev/null"
  assert "token stored in OpenBao wiki-platform" "[ -s '$MOCK_DIR/bao/cluster/mcp/wiki-platform/token' ]"
  assert "gateway YAML carries the role condition" "grep -q 'mcp.wiki.write\" in jwt.roles || \"mcp.admin\" in jwt.roles' '$T/s1.out'"
  assert "no secret in output or argv" "! grep -qE 'mocktoken|adminpw' '$T/s1.out' '$MOCK_DIR/argv.log' '$MOCK_DIR/bao-argv.log'"
  : > "$MOCK_DIR/calls.log"
  ./wiki-scope.sh platform platform/infra --ttl 7d --apply > "$T/s2.out" 2>&1 || { cat "$T/s2.out"; fails=$((fails+1)); }
  assert "scope rerun is idempotent" "[ \"\$(muts)\" = 0 ]"
  ./wiki-scope.sh platform platform/infra --revoke --apply > "$T/s3.out" 2>&1 || { cat "$T/s3.out"; fails=$((fails+1)); }
  assert "revoke removes token, bot, group, OpenBao entry" "jq -e '(.tokens|length==0) and ([.groups[].name]|index(\"AI docs platform\")|not) and ([.users[].email]|index(\"wiki-platform-bot@gedicke.dev\")|not)' '$S' >/dev/null && [ ! -e '$MOCK_DIR/bao/cluster/mcp/wiki-platform' ]"
  assert "bad scope rejected" "! ./wiki-scope.sh 'Bad Scope' x >/dev/null 2>&1"
  assert "bad ttl rejected" "! ./wiki-scope.sh a1 docs --ttl 5d >/dev/null 2>&1"
}

case "$MODE" in bootstrap) run_bootstrap;; scope) run_scope;; all) run_bootstrap; run_scope;; esac
[ "$fails" = 0 ] && echo "SELFTEST PASSED" || { echo "SELFTEST FAILED ($fails)"; exit 1; }
