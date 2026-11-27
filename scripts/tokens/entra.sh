#!/usr/bin/env bash
# Rotate an Entra app client secret: add a new one (12 months), store it in OpenBao via stdin, never display it.
#   scripts/tokens/entra.sh <app-id> [bao-path] [--apply]      (default path: cluster/entra/<app-id>, key client_secret)
# Dry-run by default: lists the existing credentials (key id and end date only). Needs `az login` and `bao login`.
# --append keeps the old secret valid, so the consumer can be switched over before the old one is deleted:
#   az ad app credential delete --id <app-id> --key-id <old key id>
set -euo pipefail
[ $# -ge 1 ] || { echo "usage: entra.sh <app-id> [bao-path] [--apply]" >&2; exit 2; }
app=$1; shift
path=cluster/entra/$app; apply=0
for a in "$@"; do case $a in --apply) apply=1 ;; cluster/*) path=$a ;; *) echo "unknown arg $a (path must start with cluster/)" >&2; exit 2 ;; esac; done
[[ $app =~ ^[0-9a-f-]{36}$ ]] || { echo "app id must be a GUID" >&2; exit 2; }
end=$(date -u -d "+12 months" +%Y-%m-%d 2>/dev/null || date -u -v+12m +%Y-%m-%d)
az ad app credential list --id "$app" --query "[].{keyId:keyId,name:displayName,end:endDateTime}" -o table
echo "would run: az ad app credential reset --id $app --append --end-date $end | bao kv patch -mount=secret $path client_secret=-"
if [ $apply = 0 ]; then echo "dry-run: nothing changed, rerun with --apply"; exit 0; fi
secret=$(az ad app credential reset --id "$app" --append --display-name "rotated-$(date +%Y%m%d)" --end-date "$end" --query password -o tsv)
[ -n "$secret" ] || { echo "az returned no secret" >&2; exit 1; }
# patch keeps other keys at this path; first write to a new path needs put
printf '%s' "$secret" | bao kv patch -mount=secret "$path" client_secret=- >/dev/null 2>&1 \
  || printf '%s' "$secret" | bao kv put -mount=secret "$path" client_secret=- >/dev/null
unset secret
echo "new secret (ends $end) stored in OpenBao secret/$path key client_secret."
echo "Next: put it into the consumer (docs/tokens.md 'How to rotate'), verify login, then delete the old key id."
