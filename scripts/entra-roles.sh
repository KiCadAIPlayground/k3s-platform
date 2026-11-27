#!/usr/bin/env bash
# Ensure the per-target app roles exist on the Entra app "MCP Gateway (k3s)" and optionally assign them.
# Dry-run by default; --apply executes. Idempotent; never removes or edits existing roles. See docs/runbooks/identity.md.
#
#   scripts/entra-roles.sh                                   # show what would be added
#   scripts/entra-roles.sh --apply                           # add the missing roles
#   scripts/entra-roles.sh --apply --assign group=pcb-team role=mcp.partdb
#   scripts/entra-roles.sh --apply --assign user=jane@example.com role=mcp.partdb.write
#
# group= needs Entra ID P1 (group-based assignment, included in Business Premium); user= takes a UPN (guests: the #EXT# form) or an object id.
# Needs: az (signed in with rights for Application.ReadWrite.All + AppRoleAssignment.ReadWrite.All), jq, uuidgen.
set -euo pipefail

APP_ID="${MCP_APP_ID:-$(cat ~/.config/entra-mcp-appid 2>/dev/null || true)}"
G=https://graph.microsoft.com/v1.0

# target|description|has write tools (yes/no). Add a line to add a role (pair).
ROLES=(
  "mslearn|Microsoft Learn docs search|no"
  "partdb|Part-DB inventory|yes"
  "github|GitHub repositories|yes"
  # kicad and pcbtools stay in the list: the roles live in the Entra tenant (additive, already assigned), but the
  # gateway has no such targets until KiCad returns on the new cluster
  "kicad|KiCad project tools|yes"
  "pcbtools|PCB tools workspace|yes"
  "wiki|Wiki.js pages (read; .write = scoped write via wiki-<scope> targets)|yes"
  "likec4|LikeC4 architecture model|no"
  "rancher|Rancher cluster management|no"
  "grafana|Grafana metrics/logs (read)|no"
)

APPLY=0 KIND="" NAME="" ROLE=""
while [ $# -gt 0 ]; do
  case $1 in
    --apply) APPLY=1 ;;
    --assign) ;;
    group=* | user=*) KIND=${1%%=*} NAME=${1#*=} ;;
    role=*) ROLE=${1#*=} ;;
    *) echo "usage: $0 [--apply] [--assign group=<name>|user=<upn> role=<value>]" >&2; exit 2 ;;
  esac
  shift
done
[ -n "$APP_ID" ] || { echo "no app id: set MCP_APP_ID or ~/.config/entra-mcp-appid" >&2; exit 1; }
if [ -n "$KIND$ROLE" ] && { [ -z "$NAME" ] || [ -z "$ROLE" ]; }; then
  echo "--assign needs group=<name>|user=<upn> and role=<value>" >&2; exit 2
fi

# mutating call: executed only with --apply
mutate() {
  if [ "$APPLY" = 1 ]; then az rest "$@" >/dev/null; else echo "  [dry-run] $2 $4"; fi
}

app=$(az rest --method GET --url "$G/applications?\$filter=appId eq '$APP_ID'&\$select=id,displayName,appRoles" | jq '.value[0]')
[ "$app" != null ] || { echo "app $APP_ID not found" >&2; exit 1; }
app_oid=$(jq -r .id <<<"$app")
echo "App: $(jq -r .displayName <<<"$app") ($APP_ID), $(jq '.appRoles|length' <<<"$app") roles"

wanted='[]'
for r in "${ROLES[@]}"; do
  IFS='|' read -r t d w <<<"$r"
  wanted=$(jq --arg t "$t" --arg d "$d" '. + [{value:("mcp."+$t), name:$d}]' <<<"$wanted")
  if [ "$w" = yes ]; then
    wanted=$(jq --arg t "$t" --arg d "$d" '. + [{value:("mcp."+$t+".write"), name:($d+" (write tools)")}]' <<<"$wanted")
  fi
done

# merge: existing roles stay untouched, missing ones are appended with a fresh id
ids=$(for _ in $(seq "$(jq length <<<"$wanted")"); do uuidgen | tr 'A-Z' 'a-z'; done | jq -R . | jq -s .)
merged=$(jq --argjson w "$wanted" --argjson ids "$ids" '
  .appRoles as $have
  | ($w | to_entries | map(select(.value.value as $v | ($have | map(.value) | index($v)) | not))) as $miss
  | {added: ($miss | map(.value.value)),
     appRoles: ($have + ($miss | map({id: $ids[.key], value: .value.value, displayName: .value.name,
        description: (.value.name + " via the MCP gateway"), isEnabled: true, allowedMemberTypes: ["User"]})))}' <<<"$app")
added=$(jq -r '.added | join(" ")' <<<"$merged")
if [ -z "$added" ]; then
  echo "Roles: all present"
else
  echo "Roles to add: $added"
  mutate --method PATCH --url "$G/applications/$app_oid" --headers "Content-Type=application/json" \
    --body "$(jq -c '{appRoles}' <<<"$merged")"
fi

[ -n "$KIND" ] || exit 0

sp=$(az rest --method GET --url "$G/servicePrincipals?\$filter=appId eq '$APP_ID'&\$select=id" | jq -r '.value[0].id')
role_id=$(jq -r --arg v "$ROLE" '.appRoles[] | select(.value == $v) | .id' <<<"$merged")
[ -n "$role_id" ] || { echo "role $ROLE is not defined (add it to ROLES)" >&2; exit 1; }
if [ "$KIND" = group ]; then
  groups=$(az rest --method GET --url "$G/groups?\$filter=displayName eq '$NAME'&\$select=id")
  [ "$(jq '.value | length' <<<"$groups")" -le 1 ] || { echo "group name '$NAME' is ambiguous" >&2; exit 1; }
  pid=$(jq -r '.value[0].id // empty' <<<"$groups")
  seg=groups
else
  if [[ $NAME =~ ^[0-9a-f]{8}-([0-9a-f]{4}-){3}[0-9a-f]{12}$ ]]; then
    pid=$NAME
  else # filter instead of /users/<upn>: guest UPNs contain #EXT#; --url-encode via jq keeps it safe
    q=$(jq -rn --arg n "$NAME" '"userPrincipalName eq '"'"'\($n)'"'"'" | @uri')
    users=$(az rest --method GET --url "$G/users?\$filter=$q&\$select=id")
    [ "$(jq '.value | length' <<<"$users")" -le 1 ] || { echo "user '$NAME' is ambiguous" >&2; exit 1; }
    pid=$(jq -r '.value[0].id // empty' <<<"$users")
  fi
  seg=users
fi
[ -n "$pid" ] || { echo "$KIND $NAME not found" >&2; exit 1; }

if az rest --method GET --url "$G/servicePrincipals/$sp/appRoleAssignedTo?\$top=999" |
  jq -e --arg p "$pid" --arg r "$role_id" '.value[] | select(.principalId == $p and .appRoleId == $r)' >/dev/null; then
  echo "Assignment $KIND=$NAME role=$ROLE: already present"
else
  echo "Assign $KIND=$NAME role=$ROLE"
  mutate --method POST --url "$G/$seg/$pid/appRoleAssignments" --headers "Content-Type=application/json" \
    --body "$(jq -nc --arg p "$pid" --arg s "$sp" --arg r "$role_id" '{principalId:$p,resourceId:$s,appRoleId:$r}')"
fi
