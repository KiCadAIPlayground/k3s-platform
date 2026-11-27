#!/usr/bin/env bash
# OpenBao secrets engines, idempotent. Dry-run by default; --apply writes. Needs BAO_ADDR + an admin token.
#   kubernetes-creds/  short-lived cluster credentials (RBAC: apps/openbao-engines)
#     bao write kubernetes-creds/creds/cluster-admin kubernetes_namespace=default cluster_role_binding=true ttl=8h  -> service_account_token
#     bao write kubernetes-creds/creds/view          kubernetes_namespace=default ttl=1h
#   ssh-client-signer/ SSH user CA: signs your public key for a few hours
#     bao write -field=signed_key ssh-client-signer/sign/root public_key=@$HOME/.ssh/id_ed25519.pub > ~/.ssh/id_ed25519-cert.pub
#     Nodes must trust the CA (sshd TrustedUserCAKeys): see docs/runbooks/openbao.md, not done by this script.
set -euo pipefail
apply=0; [ "${1:-}" = --apply ] && apply=1
run() { if [ $apply = 1 ]; then "$@"; else echo "  [dry-run] $*"; fi; }
mounts=$(bao secrets list -format=json | jq -r 'keys[]')

grep -qx 'kubernetes-creds/' <<<"$mounts" || run bao secrets enable -path=kubernetes-creds kubernetes
run bao write kubernetes-creds/config disable_local_ca_jwt=false  # in-cluster: OpenBao's own ServiceAccount + CA
for r in cluster-admin:8h:24h view:1h:8h; do
  IFS=: read -r name ttl max <<<"$r"
  run bao write "kubernetes-creds/roles/$name" allowed_kubernetes_namespaces='*' kubernetes_role_type=ClusterRole \
    kubernetes_role_name="$name" token_default_ttl="$ttl" token_max_ttl="$max"
done

grep -qx 'ssh-client-signer/' <<<"$mounts" || run bao secrets enable -path=ssh-client-signer ssh
if [ $apply = 1 ] && ! bao read ssh-client-signer/config/ca >/dev/null 2>&1; then
  bao write ssh-client-signer/config/ca generate_signing_key=true key_type=ed25519 >/dev/null
elif [ $apply = 0 ]; then echo "  [dry-run] generate SSH CA (only if none exists)"; fi
ssh_role='{"key_type":"ca","allow_user_certificates":true,"allowed_users":"root","default_user":"root","ttl":"4h","max_ttl":"24h","allowed_extensions":"permit-pty","default_extensions":{"permit-pty":""}}'
if [ $apply = 1 ]; then printf '%s' "$ssh_role" | bao write ssh-client-signer/roles/root -; else echo "  [dry-run] bao write ssh-client-signer/roles/root $ssh_role"; fi
[ $apply = 1 ] && echo "SSH CA public key (put into sshd TrustedUserCAKeys): $(bao read -field=public_key ssh-client-signer/config/ca)"
