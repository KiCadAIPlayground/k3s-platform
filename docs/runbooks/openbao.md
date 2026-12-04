# OpenBao + External Secrets (secrets)

State: scaffold for the new cluster `k3s-platform`. OpenBao is not deployed yet; its **data comes from a raft snapshot of the old cluster** (see Disaster recovery and [bootstrap](../bootstrap.md)). Secret values are never written here, only where they live.

## Overview

- OpenBao 2.7.3, Fleet bundle `apps/openbao` (chart `openbao/openbao` 0.30.8), namespace `openbao`, StatefulSet `openbao-0`.
- Raft storage on a 10Gi `hcloud-retain` PVC. Injector and CSI off. UI on, ClusterIP only (no public hostname).
- Audit log is declarative (`audit "file" "to-stdout"` in the config; OpenBao 2.x refuses enabling audit via API): `kubectl -n openbao logs openbao-0`.
- KV v2 at `secret/`. Cluster secrets live under `secret/cluster/...`:

| Path | Keys | Consumer |
|---|---|---|
| `cluster/cloudflare/tunnel-controller` | `api_token`, `account_id` | tunnel controller (`apps/tunnel-controller`) |
| `cluster/cnpg/s3` | `access_key_id`, `secret_access_key` | CNPG backups to Hetzner Object Storage |
| `cluster/netbox/{app,db,oidc}` | see [netbox](netbox.md) | NetBox |
| `cluster/wikijs/{admin,gitkey}` | `password`; `ssh-privatekey`, `known_hosts` | Wiki.js |
| `cluster/mcp/*` | `token` | MCP gateway upstream bearers |
| `cluster/partdb/app` | `APP_SECRET` | Part-DB |
| `cluster/fleet/deploykey` | `ssh-privatekey`, `known_hosts` | Fleet |

- Admin secrets (Hetzner/Cloudflare/Tailscale tokens, Entra secrets) are NOT in OpenBao (owner chose cluster secrets only for M2). They stay in `~/.config/*` (600) on the Mac.

## Config change / restart

The chart update strategy is OnDelete. After a change in `apps/openbao/values.yaml` is merged:

```sh
kubectl -n openbao delete pod openbao-0   # auto-unseals in seconds
```

## Auto-unseal key

- `seal "static"`, key id `k3s-20261123`. Key = 32 random bytes in Secret `openbao/openbao-unseal-key` (key `unseal.key`), mounted at `/openbao/unseal`. Created by hand, never in git.
- Owner copy: only in the owner's password manager (the local `~/.config` file was deleted). The key is also in the Secret above.
- Without this key the data cannot be decrypted.
- Rotation: new key id plus `previous_key` / `previous_key_id` fields (n-1 rotation): https://openbao.org/docs/configuration/seal/static/

## Init and root token

- Init done 2026-11-23 with 1 recovery share. Recovery key only in the owner's password manager (the local `~/.config/openbao-init-k3s.json` was deleted).
- Root token revoked 2026-11-23 after the owner's OIDC login worked. Emergency root: `bao operator generate-root` with the recovery key from the password manager; revoke it again afterwards.
- New root later if ever needed: `bao operator generate-root` with the recovery key.

## Admin access

No public URL. Works only via Tailscale (the Kubernetes API is tailnet-only).

```sh
export KUBECONFIG=<REPO>/cluster/kubeconfig
kubectl -n openbao port-forward svc/openbao 8200:8200
```

- UI: http://localhost:8200 -> method OIDC, role `k3s-admins` (default) -> Microsoft popup (allow popups for localhost in Safari).
- CLI:

```sh
export BAO_ADDR=http://localhost:8200
bao login -method=oidc      # callback http://localhost:8250/oidc/callback
```

- Token TTL 8h, policy `admin` (full).

### Non-interactive admin commands (token via stdin)

Use a token from `bao login -method=oidc` (or an emergency root token). Pipe it via stdin, never as an argument:

```sh
{ <PRINT_TOKEN_COMMAND>; cat <SCRIPT>; } | kubectl -n openbao exec -i openbao-0 -- sh -c 'read -r BAO_TOKEN; export BAO_TOKEN; sh -s'
```

## OIDC (Entra)

- Entra app "OpenBao (k3s)", appId `fa6bb387-954e-42b0-8541-2e5b5436e3dd`.
- Redirects: `http://localhost:8200/ui/vault/auth/oidc/oidc/callback`, `http://localhost:8250/oidc/callback`.
- Delegated openid/profile/email, `groupMembershipClaims` SecurityGroup, admin consent.
- Secret: `~/.config/entra-openbao-secret`, expires ~2027-11.
- OpenBao config: discovery `https://login.microsoftonline.com/e32ddde1-023a-4b9b-8224-04d7968fc9d1/v2.0`, `default_role` `k3s-admins`.
- Role `k3s-admins`: `user_claim` `oid`, `groups_claim` `groups`, `bound_claims` groups = `333ed3b5-3c04-4c3f-93e1-c4dff36c157f` (Entra group `k3s-admins`).
- `bound_claims` must be passed as JSON; the `key=value` CLI form fails:

```sh
bao write auth/oidc/role/<ROLE> - <<'JSON'
{ ... }
JSON
```

Rotate the Entra secret (new value from the Entra app, see `access-entra.md` in the old repo):

```sh
bao write auth/oidc/config oidc_client_secret=<NEW_SECRET>
```

## External Secrets Operator

- Kubernetes auth at `kubernetes/` (`kubernetes_host` `https://kubernetes.default.svc`). Role `eso` bound to ServiceAccount `external-secrets/external-secrets`, ttl 1h.
- Policy `eso`: read `secret/data/cluster/*`, read + list `secret/metadata/cluster/*`.
- ESO 2.15.0: Fleet bundle `apps/external-secrets` (ns `external-secrets`).
- Bundle `apps/external-secrets-config` (dependsOn ESO):
  - ClusterSecretStore `openbao` (vault provider, `http://openbao.openbao.svc:8200`, path `secret`, v2, kubernetes auth role `eso`).
  - ExternalSecrets in the config bundle: `fleet-local/fleet-k3s-platform-deploykey` (template type `kubernetes.io/ssh-auth`); the apps carry their own ExternalSecrets in their bundles.
- `refreshInterval` 1h.
- On a fresh cluster the deploy-key Secret is created by hand first (bootstrap); the ExternalSecret then takes it over once OpenBao is restored.

```sh
kubectl get clustersecretstore openbao
kubectl get externalsecrets -A
# force a sync
kubectl -n <NAMESPACE> annotate externalsecret <NAME> force-sync=$(date +%s) --overwrite
```

## Policies as code

`apps/openbao/policies/*.hcl` is the source of truth (file name = policy name): `eso` (legacy, all of `cluster/`), read-only `eso-<ns>` policies for `tunnel` (`cloudflare-tunnel`), `partdb`, `fleet`, `docs`, `mcp` (paths exactly as that namespace's ExternalSecrets use them; `netbox`, `monitoring`, `logseq` still use the legacy `eso` role), `token-rotator` (update/patch on the rotated `cluster/mcp/*` paths, a placeholder path until one exists) and `claude-operator`. `admin` is not in git.

```sh
scripts/bao-apply-policies.sh            # dry-run: diff per policy against `bao policy read`
scripts/bao-apply-policies.sh --apply    # bao policy write
scripts/bao-k8s-roles.sh [--apply]       # k8s auth roles eso-<ns> (SA <ns>/eso) and token-rotator
```

All scripts here need `BAO_ADDR` (port-forward) and an owner login with `admin`. Policy change = edit the file, PR, run `--apply`.

## claude-operator login (Claude Code)

Own OIDC role, never the owner's `admin` token: TTL 8h, max 24h, policy `claude-operator`: create/update/patch on `secret/data/cluster/*` but **no read** of values, metadata read/list only (no update: it allows version pruning), explicit deny on `cluster/cloudflared/*` and `cluster/cloudflare/*`, `cluster/fleet/*`, `cluster/github-app`, `cluster/openbao/*`, read of policies, no delete, nothing on seal or auth.

```sh
scripts/bao-oidc-claude-operator.sh [--apply]   # owner, once: clones role k3s-admins (redirects, scopes, claims, same Entra group; GROUP_ID= overrides) as claude-operator
bao login -method=oidc role=claude-operator      # owner, in the browser; the token lands in ~/.vault-token for the CLI
```

**AppRole (no browser, set up 2026-12-02):** same policy, for sessions without a popup. Owner, once and every 90 days
(the secret_id TTL), with an admin login:

```sh
bao auth list | grep -q approle || bao auth enable approle
bao write auth/approle/role/claude-operator token_policies=claude-operator token_ttl=8h token_max_ttl=24h secret_id_ttl=90d
(umask 077; bao read -field=role_id auth/approle/role/claude-operator/role-id > ~/.config/bao-claude-role-id
 bao write -f -field=secret_id auth/approle/role/claude-operator/secret-id > ~/.config/bao-claude-secret-id)
```

Claude logs in with `scripts/bao-claude-login.sh`. Anyone who can read the two files gets the same write-only access, so
they stay mode 600 on the owner's Mac only. Revoke: `bao write auth/approle/role/claude-operator/secret-id-accessor/destroy ...`
or delete the role.

Claude then uses the `bao` CLI with that token. D-23 stays: there is no OpenBao MCP. D-23: the owner reads secrets, Claude only writes new app secrets (values via stdin, never printed) and cannot read any back.

## Per-namespace SecretStores (prepared, not live)

`scripts/bao/secretstores/secretstores.yaml` holds a ServiceAccount `eso` and a `SecretStore openbao` per namespace (role `eso-<ns>`). It sits outside every Fleet path on purpose; the ClusterSecretStore `openbao` and role `eso` stay in place. Switch-over order (follow-up PR):

1. `scripts/bao-apply-policies.sh --apply`, then `scripts/bao-k8s-roles.sh --apply`.
2. Move each namespace's SA + SecretStore into the owning bundle (the namespace must exist first) and, in the same PR, change that namespace's ExternalSecrets to `secretStoreRef: {kind: SecretStore, name: openbao}`.
3. After merge: `kubectl get secretstore -A` must be `Valid` and `kubectl get externalsecrets -A` all `SecretSynced` (force a sync with the annotation above).
4. Only when every namespace is switched: delete the ClusterSecretStore, then role `eso` and policy `eso`.

## Secrets engines: `kubernetes-creds/` and `ssh-client-signer/`
`scripts/bao-engines.sh [--apply]` (owner, dry-run by default, needs `BAO_ADDR` and an admin token) enables two engines next to KV:
- **`kubernetes-creds/`**: short-lived cluster credentials. Roles `cluster-admin` (TTL 8h, max 24h) and `view` (1h, max 8h). OpenBao's own ServiceAccount creates the temporary ServiceAccount and binding; its RBAC is in `apps/openbao-engines/rbac.yaml` (may bind only `cluster-admin`, `view`, `edit`). Example: `bao write kubernetes-creds/creds/view kubernetes_namespace=default ttl=1h` returns a `service_account_token`.
- **`ssh-client-signer/`**: SSH user CA (ed25519). Role `root` signs a public key for 4h (max 24h): `bao write -field=signed_key ssh-client-signer/sign/root public_key=@$HOME/.ssh/id_ed25519.pub > ~/.ssh/id_ed25519-cert.pub`. The nodes must trust the CA through `TrustedUserCAKeys` in sshd. The script prints the CA public key but does not install it, and no file in this repo does that yet.

Not verified here: whether both engines are already enabled on the live OpenBao (needs an owner token).

## Reloader and token rotation

- `apps/reloader` (Stakater Reloader 1.4.25, chart 2.2.21, installed in namespace `logseq`, `watchGlobally: false`: namespaced Roles only, no cluster-wide Secret read). It only restarts workloads that carry `secret.reloader.stakater.com/reload: "<secret>"`: today Deployment `logseq-desktop` (`logseq-app`). To cover another namespace, add another bundle directory with its own `defaultNamespace` (one release per namespace); do not switch to global watch without accepting cluster-wide Secret read. The old cluster ran it in `kicad`, which is deferred.
- The gateway needs no annotation: the agentgateway controller has `get/list/watch` on Secrets and re-reads its upstream tokens itself.
- `apps/token-rotation`: CronJob `rotate-tokens` (1st of the month 03:00, **`suspend: true`**), SA `token-rotator`, image pinned by digest (same as the server). The rotation list `PATHS` in `rotation.yaml` holds `cluster/mcp/kicad cluster/mcp/krt` (the bearers of the kicad and pcbtools gateway targets), with matching update/patch lines in `apps/openbao/policies/token-rotator.hcl`. To add one: add a path (both ends of the token must read the same OpenBao key) plus an update/patch line in `apps/openbao/policies/token-rotator.hcl`.
- Enable: run both `--apply` scripts, merge, test with `kubectl -n token-rotation create job rotate-test --from=cronjob/rotate-tokens` (works while suspended), then set `suspend: false` by PR.

## Add a new secret for an app

1. Write it to OpenBao (JSON via stdin `-` also works):

```sh
bao kv put -mount=secret cluster/<APP>/<NAME> <KEY>=<VALUE>
```

2. Add an ExternalSecret in `apps/external-secrets-config` (or the app's bundle) referencing `cluster/<APP>/<NAME>` + property. For keys with dots prefer `dataFrom: [{extract: {key: cluster/<APP>/<NAME>}}]`.
3. Secrets outside `cluster/` need a change to policy `eso`.

## Disaster recovery and the move to the new cluster

Raft snapshots are the backup (`bao operator raft snapshot save`); a snapshot CronJob is still open (N-12), the CNPG backups do not cover OpenBao. The unseal key is **static** (`seal "static"`), so a restored snapshot needs the same key `k3s-20261123`.

Move from the old cluster (owner, root or a token with `sys/storage/raft/snapshot` rights; the only remaining read access to the old cluster):
1. Old cluster, once: `kubectl -n openbao port-forward svc/openbao 8200:8200`, `export BAO_ADDR=http://localhost:8200`, `bao login -method=oidc`, `bao operator raft snapshot save ~/openbao-old.snap` (file mode 600; it contains all secrets, treat like a key; delete after the restore).
2. New cluster, after the OpenBao bundle is up: create Secret `openbao/openbao-unseal-key` (key `unseal.key`, the same 32 bytes from the password manager) **before** Fleet starts the pod, via stdin or a 600 file.
3. Fresh OpenBao on the new cluster must be initialised once (`bao operator init -recovery-shares=1 -recovery-threshold=1`; with the static seal this yields a recovery key, not unseal keys). Then restore over it: `bao operator raft snapshot restore -force ~/openbao-old.snap`. The restored data brings back the old policies, auth methods (OIDC role `k3s-admins`, Kubernetes auth `eso`) and KV; the old recovery key and root-token state come with it, so use the **old recovery key** for `generate-root` afterwards.
3b. If the pod shows sealed after the restore: `kubectl -n openbao delete pod openbao-0` (auto-unseals with the mounted static key).
4. The Kubernetes auth config (`kubernetes_host https://kubernetes.default.svc`) is generic, but the token reviewer JWT of the old cluster is stale: re-run `bao write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc` from inside the new cluster (or exec in the pod), then `scripts/bao-k8s-roles.sh --apply` if roles were missing.
5. Check `kubectl get clustersecretstore openbao` is Valid and `kubectl get externalsecrets -A` all `SecretSynced`.
6. Add the new keys that did not exist on the old cluster: `cluster/cloudflare/tunnel-controller`, `cluster/cnpg/s3` (see [dns](dns.md), [cnpg](cnpg.md)).

- PVC lost without a snapshot: data is lost, re-enter the secrets. The PVC uses `hcloud-retain`, so the Hetzner volume survives deleting the PVC and can be re-attached by hand.


## Adding a secret (owner pastes it in the UI)

Routine since 2026-11-27: Claude never handles secret values.
1. Claude writes the path with every key set to `REPLACE_ME` and custom metadata (purpose, consumer, rotation), using the write-only `claude-operator` login, e.g. `bao kv put -mount=secret cluster/<app>/<name> key=REPLACE_ME` plus `bao kv metadata put -custom-metadata=purpose=... cluster/<app>/<name>`.
2. Claude tells the owner the path and which key gets which value.
3. Owner opens https://openbao.gedicke.dev (Cloudflare Access with Entra, then OpenBao OIDC login) → Secrets → `secret/` → the path → **Create new version** → paste → Save.
4. Consumers must treat `REPLACE_ME` as missing and fail.

UI hostname setup (owner, once on the new cluster): Cloudflare Access app for `openbao.gedicke.dev` limited to the owner/k3s-admins; add `https://openbao.gedicke.dev/ui/vault/auth/oidc/oidc/callback` to the Entra app's redirect URIs and to the OIDC role's `allowed_redirect_uris`; then remove the `disable-dns-management` line (PR).
