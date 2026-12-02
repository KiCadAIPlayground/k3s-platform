#!/usr/bin/env bash
# Create (or reuse) an Entra app registration for one cluster app, idempotently. Dry run by default; --apply executes.
#   scripts/entra-app.sh --name "NetBox (k3s)" --redirect https://netbox.gedicke.dev/oauth/complete/azuread-v2-tenant-oauth2/ \
#     --bao cluster/netbox/oidc [--role netbox.admin=k3s-admins] [--role netbox.user=pcb-team] [--apply]
#   --secret-file <path> instead of --bao: the new secret goes to a mode-600 file on this Mac (for apps configured in their own UI,
#   e.g. Rancher, or while no OpenBao write login exists); pbcopy < <path> to paste it, delete the file afterwards.
# Does: app registration (single tenant, web redirect), app roles (added, never removed), enterprise app with
# "assignment required", group -> role assignments, and a NEW client secret (12 months) written straight to OpenBao
# (client_id, client_secret, tenant_id) via stdin. The secret is never printed. A secret is only minted when the
# OpenBao path has no client_secret yet (use --rotate to add a new one; old ones expire on their own).
# Needs: az (signed in), jq, bao with BAO_ADDR + a token that may write the path (owner login or claude-operator).
set -euo pipefail
name="" redirect="" bao_path="" secret_file="" apply=0 rotate=0; roles=()
while [ $# -gt 0 ]; do
  case $1 in
    --name) name=$2; shift 2 ;;
    --redirect) redirect=$2; shift 2 ;;
    --bao) bao_path=$2; shift 2 ;;
    --secret-file) secret_file=$2; shift 2 ;;
    --role) roles+=("$2"); shift 2 ;;
    --apply) apply=1; shift ;;
    --rotate) rotate=1; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$name" ] && [ -n "$redirect" ] && [ -n "$bao_path$secret_file" ] || { sed -n '2,10p' "$0" >&2; exit 2; }
for r in "${roles[@]:-}"; do [ -z "$r" ] || [[ $r =~ ^[a-z0-9.]+=[A-Za-z0-9._\ -]+$ ]] || { echo "bad --role '$r' (value=GroupName)" >&2; exit 2; }; done
run() { if [ $apply = 1 ]; then "$@"; else echo "  [dry-run] $*" | cut -c1-200; fi; }
tenant=$(az account show --query tenantId -o tsv)
app=$(az ad app list --display-name "$name" --query "[0]" -o json); [ -n "$app" ] || app=null
echo "app '$name': $( [ "$app" = null ] && echo "missing, will be created" || echo "exists ($(jq -r .appId <<<"$app"))" )"

# desired roles = existing + new (stable ids for existing values)
want=$(printf '%s\n' "${roles[@]:-}" | sed '/^$/d' | cut -d= -f1 | sort -u)
existing=$( [ "$app" = null ] && echo '[]' || jq '.appRoles' <<<"$app")
merged=$(jq --arg want "$want" '
  . as $ex | ($want | split("\n") | map(select(length>0))) as $vals |
  $ex + [ $vals[] | select(. as $v | ($ex | map(.value) | index($v)) | not) |
          {allowedMemberTypes: ["User"], description: ., displayName: ., isEnabled: true, value: ., id: null} ]' <<<"$existing")
new_roles=$(jq -r '[.[] | select(.id == null) | .value] | join(" ")' <<<"$merged")
echo "roles to add: ${new_roles:-none}"

if [ "$app" = null ]; then
  run az ad app create --display-name "$name" --sign-in-audience AzureADMyOrg --web-redirect-uris "$redirect" -o none
  [ $apply = 1 ] && { app=$(az ad app list --display-name "$name" --query "[0]" -o json); [ -n "$app" ] || app=null; }
else
  jq -e --arg r "$redirect" '.web.redirectUris | index($r)' <<<"$app" >/dev/null || run az ad app update --id "$(jq -r .appId <<<"$app")" --web-redirect-uris $(jq -r '.web.redirectUris[]' <<<"$app") "$redirect"
fi
appid=$( [ "$app" = null ] && echo "<new>" || jq -r .appId <<<"$app")

if [ -n "$new_roles" ] && [ "$appid" != "<new>" ]; then
  # give each new role its own uuid; existing roles keep theirs
  body=$(jq -c '.' <<<"$merged"); while jq -e 'map(.id == null) | any' <<<"$body" >/dev/null; do body=$(jq -c --arg u "$(uuidgen | tr A-Z a-z)" '(first(.[] | select(.id == null)) | .id) = $u' <<<"$body"); done
  run az ad app update --id "$appid" --app-roles "$body"
fi

if [ "$appid" != "<new>" ]; then
  sp=$(az ad sp list --filter "appId eq '$appid'" --query "[0].id" -o tsv)
  [ -n "$sp" ] || { run az ad sp create --id "$appid" -o none; [ $apply = 1 ] && sp=$(az ad sp list --filter "appId eq '$appid'" --query "[0].id" -o tsv); }
  [ -n "$sp" ] && run az ad sp update --id "$sp" --set appRoleAssignmentRequired=true
  for r in "${roles[@]:-}"; do
    [ -n "$r" ] || continue
    value=${r%%=*} group=${r#*=}
    gids=$(az ad group list --filter "displayName eq '$group'" --query "[].id" -o tsv)
    [ "$(wc -w <<<"$gids" | tr -d ' ')" = 1 ] || { echo "group '$group': need exactly one match" >&2; exit 1; }
    rid=$(az ad app show --id "$appid" --query "appRoles[?value=='$value'].id | [0]" -o tsv 2>/dev/null || true)
    if [ -z "$sp" ] || [ -z "$rid" ]; then echo "  [dry-run] assign $group -> $value (after app/roles exist)"; continue; fi
    have=$(az rest --method GET --url "https://graph.microsoft.com/v1.0/servicePrincipals/$sp/appRoleAssignedTo" --query "value[?principalId=='$gids' && appRoleId=='$rid'] | length(@)" -o tsv)
    [ "$have" != 0 ] && { echo "  $group -> $value: already assigned"; continue; }
    run az rest --method POST --url "https://graph.microsoft.com/v1.0/servicePrincipals/$sp/appRoleAssignedTo" \
      --headers Content-Type=application/json --body "{\"principalId\":\"$gids\",\"resourceId\":\"$sp\",\"appRoleId\":\"$rid\"}" -o none
  done
fi

if [ -n "$secret_file" ]; then # client secret -> local 600 file (only if the file does not exist yet, or --rotate)
  if [ -s "$secret_file" ] && [ $rotate = 0 ]; then echo "$secret_file exists: not minting a new secret (--rotate to force)"; exit 0; fi
  if [ $apply = 1 ] && [ "$appid" != "<new>" ]; then
    (umask 077; az ad app credential reset --id "$appid" --append --display-name "k3s $(date +%F)" --years 1 --query password -o tsv > "$secret_file")
    echo "client secret (12 months) written to $secret_file (600). client_id=$appid tenant_id=$tenant"
  else
    echo "  [dry-run] new client secret (12 months) -> $secret_file"
  fi
  exit 0
fi

# client secret -> OpenBao (only if none stored yet, or --rotate)
stored=$( { bao kv get -format=json -mount=secret "$bao_path" 2>/dev/null || true; } | jq -r '.data.data.client_secret // empty' | wc -c | tr -d ' ')
if [ "$stored" -gt 1 ] && [ $rotate = 0 ]; then echo "OpenBao $bao_path has a client_secret: not minting a new one (--rotate to force)"; exit 0; fi
if [ $apply = 1 ] && [ "$appid" != "<new>" ]; then
  az ad app credential reset --id "$appid" --append --display-name "k3s $(date +%F)" --years 1 --query password -o tsv \
    | jq -R --arg id "$appid" --arg t "$tenant" '{client_id: $id, client_secret: ., tenant_id: $t}' \
    | bao kv put -mount=secret "$bao_path" - >/dev/null
  echo "client secret (12 months) written to OpenBao $bao_path (client_id, client_secret, tenant_id)"
else
  echo "  [dry-run] new client secret (12 months) -> OpenBao $bao_path (client_id, client_secret, tenant_id)"
fi
