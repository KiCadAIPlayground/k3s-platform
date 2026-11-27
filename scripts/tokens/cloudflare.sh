#!/usr/bin/env bash
# Mint a scoped, expiring Cloudflare API token. Dry-run by default (prints the request without any secret), --apply creates it.
#   scripts/tokens/cloudflare.sh tunnel-controller|tunnel|dns|access|opentofu|mcp [--apply] [--bao]
# tunnel-controller = the one token apps/tunnel-controller needs (Account: Cloudflare Tunnel Edit + Zone gedicke.dev: DNS Edit, Zone Read).
# Needs: CF_ACCOUNT_ID, CF_ZONE_ID (gedicke.dev) in the environment (not secrets), and a bootstrap token with "API Tokens: Edit"
# in ~/.config/cloudflare-bootstrap-token (mode 600, Mac only). The new token value goes to a 600 file
# ~/.config/cloudflare-<profile>-token, or with --bao to OpenBao secret/cluster/cloudflare/<profile> (key api_token, as apps/tunnel-controller expects), via stdin.
# The value is never printed. Lifetime: DAYS (default 90).
set -euo pipefail
profile=${1:?usage: cloudflare.sh tunnel-controller|tunnel|dns|access|opentofu|mcp [--apply] [--bao]}; shift
apply=0; bao=0
for a in "$@"; do case $a in --apply) apply=1 ;; --bao) bao=1 ;; *) echo "unknown arg $a" >&2; exit 2 ;; esac; done
: "${CF_ACCOUNT_ID:?}" "${CF_ZONE_ID:?}"
days=${DAYS:-90}
boot=${HOME}/.config/cloudflare-bootstrap-token
acct="com.cloudflare.api.account.$CF_ACCOUNT_ID"; zone="com.cloudflare.api.account.zone.$CF_ZONE_ID"
case $profile in
  tunnel-controller) groups=("Cloudflare Tunnel Write"); res=$acct; groups2=("DNS Write" "Zone Read"); res2=$zone ;; # second policy on the zone
  tunnel) groups=("Cloudflare Tunnel Write"); res=$acct ;;
  dns)    groups=("DNS Write"); res=$zone ;; # only zone gedicke.dev
  access) groups=("Access: Apps and Policies Write" "Access: Organizations, Identity Providers, and Groups Write"); res=$acct ;;
  # OpenTofu (infra/cloudflare): manages Access apps + policies, only reads IdPs/groups and the zone
  opentofu) groups=("Access: Apps and Policies Write" "Access: Organizations, Identity Providers, and Groups Read"); res=$acct
            groups2=("DNS Read" "Zone Read"); res2=$zone ;;
  # Cloudflare MCP in the gateway (OpenBao cluster/mcp/cloudflare): read-only to start with
  mcp) groups=("Account Settings Read" "Access: Apps and Policies Read" "Cloudflare Tunnel Read" "Workers Scripts Read" "Account Analytics Read"); res=$acct
       groups2=("Zone Read" "DNS Read" "Analytics Read"); res2=$zone ;;
  *) echo "profile must be tunnel-controller, tunnel, dns, access, opentofu or mcp" >&2; exit 2 ;;
esac
expires=$(date -u -d "+$days days" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v+"${days}"d +%Y-%m-%dT%H:%M:%SZ)
cf() { # curl with the bootstrap token passed through a config on stdin, not argv
  printf 'header = "Authorization: Bearer %s"\n' "$(cat "$boot")" | curl -fsS -K - -H 'Content-Type: application/json' "$@"
}
[ -r "$boot" ] || { echo "missing $boot (bootstrap token with API Tokens: Edit)" >&2; exit 1; }
[ "$(stat -f %Lp "$boot" 2>/dev/null || stat -c %a "$boot")" = 600 ] || { echo "$boot must be mode 600" >&2; exit 1; }
perms=$(cf https://api.cloudflare.com/client/v4/user/tokens/permission_groups)
policy() { # resource group-name... -> one policy object; fails if a group name is unknown
  local r=$1; shift
  # some names exist twice (account and zone scope): keep the group whose scope matches the resource type
  local scope=com.cloudflare.api.account; [[ $r == *.zone.* ]] && scope=com.cloudflare.api.account.zone
  local ids; ids=$(jq -c --arg scope "$scope" --argjson want "$(printf '%s\n' "$@" | jq -R . | jq -sc .)" '[.result[] | select((.name as $n | $want | index($n)) and (.scopes | index($scope))) | {id}]' <<<"$perms")
  [ "$(jq length <<<"$ids")" = "$#" ] || { echo "permission group names not found: $*" >&2; exit 1; }
  jq -nc --arg res "$r" --argjson ids "$ids" '{effect: "allow", resources: {($res): "*"}, permission_groups: $ids}'
}
policies=$(policy "$res" "${groups[@]}")
if [ -n "${res2:-}" ]; then policies="$policies,$(policy "$res2" "${groups2[@]}")"; fi
body=$(jq -nc --arg name "k3s-$profile-$(date +%Y%m%d)" --arg exp "$expires" --argjson pol "[$policies]" '{name: $name, expires_on: $exp, policies: $pol}')
echo "POST /user/tokens  $body"
jq -e . <<<"$body" >/dev/null || { echo "empty or invalid request body" >&2; exit 1; }
if [ $apply = 0 ]; then echo "dry-run: nothing created, rerun with --apply"; exit 0; fi
value=$(cf -X POST --data-binary "$body" https://api.cloudflare.com/client/v4/user/tokens | jq -er '.result.value')
if [ $bao = 1 ]; then
  # tunnel-controller reads the key api_token (apps/tunnel-controller/overlay/secrets.yaml); the others use token.
  # patch keeps other keys of the path (e.g. account_id); put creates the path on first use.
  key=token; [ "$profile" = tunnel-controller ] && key=api_token
  path="cluster/cloudflare/$profile"; [ "$profile" = mcp ] && path=cluster/mcp/cloudflare # gateway target reads it there
  printf '%s' "$value" | bao kv patch -mount=secret "$path" "$key=-" >/dev/null 2>&1 \
    || printf '%s' "$value" | bao kv put -mount=secret "$path" "$key=-" >/dev/null
  echo "stored in OpenBao secret/$path, expires $expires"
else
  out=$HOME/.config/cloudflare-$profile-token; (umask 077; printf '%s' "$value" > "$out")
  echo "written to $out (600), expires $expires"
fi
echo "Next: switch the consumer to the new token, then delete the old one in the dashboard (My Profile > API Tokens)."
