#!/usr/bin/env bash
# Create the Entra app "Homarr (k3s)" for https://homarr.gedicke.dev: web redirect, app roles homarr.admin / homarr.user,
# a 12-month client secret written straight to OpenBao (secret/cluster/homarr/oidc), never printed. Dry-run by default.
# An existing app is left alone (roles are only checked); rotate the secret with scripts/tokens/entra.sh.
#
#   scripts/entra-app-homarr.sh            # show what would happen
#   scripts/entra-app-homarr.sh --apply    # needs az (Application.ReadWrite.All), jq, uuidgen, and bao logged in (BAO_ADDR)
# Assign users/groups afterwards: scripts/entra-roles.sh-style, see docs/runbooks/homarr.md.
set -euo pipefail
NAME="Homarr (k3s)"
REDIRECT="https://homarr.gedicke.dev/api/auth/callback/oidc"
G=https://graph.microsoft.com/v1.0
apply=0
case "${1:-}" in --apply) apply=1 ;; "") ;; *) echo "usage: $0 [--apply]" >&2; exit 2 ;; esac

app=$(az rest --method GET --url "$G/applications?\$filter=displayName eq '$NAME'&\$select=id,appId,appRoles" | jq '.value[0]')
roles=$(jq -nc --arg a "$(uuidgen | tr A-Z a-z)" --arg u "$(uuidgen | tr A-Z a-z)" '[
  {id:$a, value:"homarr.admin", displayName:"Homarr admin", description:"Homarr administrators", isEnabled:true, allowedMemberTypes:["User"]},
  {id:$u, value:"homarr.user", displayName:"Homarr user", description:"Homarr users", isEnabled:true, allowedMemberTypes:["User"]}]')

if [ "$app" != null ]; then
  echo "App exists: $(jq -r .appId <<<"$app"); checking roles only"
  have=$(jq -r '[.appRoles[].value] | join(" ")' <<<"$app")
  for r in homarr.admin homarr.user; do case " $have " in *" $r "*) ;; *) echo "missing role $r: add it in the portal or delete the app and rerun" >&2 ;; esac; done
  exit 0
fi
echo "Would create app '$NAME' (single tenant), redirect $REDIRECT, roles homarr.admin homarr.user,"
echo "service principal with assignment required, 12-month secret -> bao kv put secret/cluster/homarr/oidc client_id= client_secret=-"
[ $apply = 1 ] || { echo "dry-run: nothing written, rerun with --apply"; exit 0; }

bao token lookup >/dev/null 2>&1 || { echo "bao not logged in (BAO_ADDR / bao login)" >&2; exit 1; }
created=$(az rest --method POST --url "$G/applications" --headers "Content-Type=application/json" --body "$(jq -nc --arg n "$NAME" --arg r "$REDIRECT" --argjson roles "$roles" \
  '{displayName:$n, signInAudience:"AzureADMyOrg", web:{redirectUris:[$r]}, appRoles:$roles}')")
oid=$(jq -r .id <<<"$created"); appid=$(jq -r .appId <<<"$created")
az rest --method POST --url "$G/servicePrincipals" --headers "Content-Type=application/json" \
  --body "$(jq -nc --arg a "$appid" '{appId:$a, appRoleAssignmentRequired:true}')" >/dev/null
end=$(date -u -v+12m +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '+12 months' +%Y-%m-%dT%H:%M:%SZ)
# secret goes through a pipe into bao stdin only; neither stdout nor a file ever holds it
az rest --method POST --url "$G/applications/$oid/addPassword" --headers "Content-Type=application/json" \
  --body "$(jq -nc --arg e "$end" '{passwordCredential:{displayName:"k3s",endDateTime:$e}}')" --query secretText -o tsv |
  tr -d '\n' | bao kv put -mount=secret cluster/homarr/oidc client_id="$appid" client_secret=- >/dev/null
echo "Created $appid; client_id and client_secret written to secret/cluster/homarr/oidc. Secret expires $end: rotate before then."
