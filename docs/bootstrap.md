# Bootstrap: a fresh cluster, in order

Order matters: secrets before apps, OpenBao data before ESO, the tunnel before hostnames move. Steps marked **OWNER** need the owner (money, outside systems, secrets); Claude prepares, never runs them without a clear OK. No secret value is ever typed into chat: stdin or mode-600 files.

Prerequisites on the Mac: `hetzner-k3s` (>= 2.18), `kubectl`, `helm`, `bao`, `tailscale` running, an SSH key at the paths in the config, this repo checked out. Env: `HCLOUD_TOKEN`, `TAILSCALE_AUTH_KEY` (from files, see [fleet](runbooks/fleet.md) and [tokens](runbooks/tokens.md)).

## 0. Test cluster first (`k3s-test`) **OWNER: OK for the cost, about EUR 0.05-0.10/hour**
Same steps as below with `cluster/test_config.yaml`, a throwaway hostname and a reusable, pre-approved Tailscale key (revoke afterwards); delete the same day.
```sh
cd cluster
HCLOUD_TOKEN=... TAILSCALE_AUTH_KEY=... hetzner-k3s create --config test_config.yaml
export KUBECONFIG=$PWD/kubeconfig-test
```
Checklist (all green before the real cluster): node is AlmaLinux 9 with SELinux enforcing (`getenforce` over SSH); a PVC on `hcloud-retain` binds and is writable (also with SELinux labels); a Selkies pod (Logseq image) runs; `kubectl top nodes` works; a pod with `nodeSelector workload=burst` and the toleration starts a node and the node goes back to 0 after about 3 minutes; the tunnel controller serves `test.gedicke.dev`; CNPG creates a Cluster and a backup plus restore through the bucket works; `hetzner-k3s delete` then `hcloud server list`, `volume list` (Retain volumes stay: delete by hand!), `primary-ip list` are empty.

**Test results k3s-test, 2026-11-27** (first run, deleted the same day):
- OK: AlmaLinux 9.9 on master and burst node, metrics-server, PVC on `hcloud-retain` (write/read with `fsGroup`), Selkies pod, CNPG with `pgvector` 0.8.7, burst scale-up in ~1 min.
- Scale-down took ~15 min (892 s), not ~3 min: the autoscaler's unneeded time plus check interval. Tune `scale-down-unneeded-time` if idle burst minutes matter.
- **SELinux:** the Hetzner `alma-9` image is **permissive**. With `setenforce 1` and the k3s option `selinux: true`, workloads run as `container_t` (privileged CSI pods as `spc_t`) and all of the above kept working. Both settings are now root-level `additional_pre_k3s_commands` in both configs (root level so autoscaled nodes get them). Denial count (`ausearch -m avc`) not collected yet: recheck on the next test cluster.
- **Round 3 (2026-11-27):** SELinux enforcing + k3s `selinux: true` came up automatically from the config; `ausearch -m avc` showed **0 denials** with all test workloads and the tunnel connector running.
- **Tunnel controller (round 3):** with the scoped token and tunnel name `k3s-test` it created a remote-managed tunnel, the proxied CNAME plus an ownership TXT `_ctic_managed.<host>`; `https://test.gedicke.dev` answered 200; deleting the Ingress removed both records. Existing hostnames on the old tunnel were untouched. The controller does not delete its tunnel: remove it via the API after deleting a cluster. Image tag must be `0.1.0` (not `v0.1.0`).
- hetzner-k3s writes `additional_*_commands` **unquoted** into cloud-init: no `': '` in commands (verify.sh checks). It also installs `fail2ban` + `wireguard` via dnf, which AlmaLinux 9 does not have without EPEL: cloud-init reports an error, nothing else breaks, but fail2ban is missing.
- Not tested yet: CNPG backup/restore through the bucket, Wiki.js page rules (W8): test on the real cluster.
- hetzner-k3s gotchas: the SSH key already exists as `k3s` (`existing_ssh_key_name`, delete skips it); `delete` reads the cluster name from stdin; Retain volumes stay after delete and must be removed by hand.


## 1. Create the cluster **OWNER: OK for CPX42, EUR 58.99/month**
```sh
cd cluster
HCLOUD_TOKEN=... TAILSCALE_AUTH_KEY=... hetzner-k3s create --config cluster_config.yaml
export KUBECONFIG=$PWD/kubeconfig      # API is reachable over Tailscale only
kubectl get nodes -o wide              # one Ready master, OS AlmaLinux
kubectl get sc                         # hcloud-volumes (default) exists; hcloud-retain comes from Fleet
```
Autoscaler: `kubectl -n kube-system get deploy cluster-autoscaler` (image tag must be v1.36.x, matching k3s 1.36). The burst pools stay at 0 nodes.
Delete later: set `protect_against_deletion: false`, `hetzner-k3s delete`, then remove leftovers by hand (Tailscale machines, Retain volumes, DNS).

## 2. Gateway API CRDs (before the gateway bundles)
```sh
kubectl apply --server-side --force-conflicts -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/experimental-install.yaml
```

## 3. Rancher (includes Fleet) , manual Helm
Fleet runs inside Rancher, so Rancher cannot be a Fleet bundle. No cert-manager needed here (`tls: external`).
```sh
helm repo add rancher-stable https://releases.rancher.com/server-charts/stable
helm upgrade --install rancher rancher-stable/rancher --version 2.15.3 \
  -n cattle-system --create-namespace -f apps/rancher/values.yaml
kubectl -n cattle-system rollout status deploy/rancher
kubectl -n fleet-local get gitrepo   # namespace exists once Fleet is up
```
First login (**OWNER**): until `rancher.gedicke.dev` moves to this cluster the old cluster serves that name, so reach the new Rancher by `kubectl -n cattle-system port-forward svc/rancher 8443:80` and set the admin password immediately (bootstrap password: `kubectl -n cattle-system get secret bootstrap-secret -o go-template='{{.data.bootstrapPassword|base64decode}}{{"\n"}}'`). Server URL: `https://rancher.gedicke.dev`. The chart's Ingress (class `cloudflare-tunnel`) does nothing until the tunnel controller runs. Rancher also brings its own Fleet, webhook and turtles; check `kubectl get pods -A` is calm before continuing.

## 4. Fleet access to this private repo, then the GitRepo
**OWNER:** the deploy key. If it exists already (OpenBao `cluster/fleet/deploykey`), use that; otherwise:
```sh
ssh-keygen -t ed25519 -N '' -C fleet@k3s-platform -f ~/.config/fleet-k3s-platform-deploykey   # never print it
gh repo deploy-key add ~/.config/fleet-k3s-platform-deploykey.pub -R KiCadAIPlayground/k3s-platform -t fleet@k3s-platform   # read-only (no --allow-write)
```
(A GitHub App would avoid per-repo keys but Fleet's git-over-SSH path uses the deploy key; see [fleet](runbooks/fleet.md).) Then create the Secret by hand (ESO does not exist yet; the ExternalSecret of the same name takes it over later):
```sh
curl -s https://api.github.com/meta | python3 -c 'import json,sys; print("\n".join("github.com "+k for k in json.load(sys.stdin)["ssh_keys"]))' > /tmp/gh_known_hosts
kubectl -n fleet-local create secret generic fleet-k3s-platform-deploykey --type=kubernetes.io/ssh-auth \
  --from-file=ssh-privatekey=$HOME/.config/fleet-k3s-platform-deploykey --from-file=known_hosts=/tmp/gh_known_hosts
```
**Stage 1 GitRepo** (only the paths needed up to OpenBao; apply this instead of the full file, otherwise every bundle starts at once and waits for secrets that do not exist yet):
```sh
kubectl apply -f - <<'YAML'
apiVersion: fleet.cattle.io/v1alpha1
kind: GitRepo
metadata: {name: k3s-platform, namespace: fleet-local}
spec:
  repo: git@github.com:KiCadAIPlayground/k3s-platform.git
  branch: main
  clientSecretName: fleet-k3s-platform-deploykey
  paths: [apps/storageclass, apps/external-secrets, apps/openbao]
YAML
kubectl -n fleet-local get gitrepo,bundles
```

## 5. OpenBao
Before Fleet can start the pod, create the static unseal key Secret (**OWNER**: the same 32 bytes as on the old cluster, from the password manager, so the snapshot restore decrypts; key id `k3s-20261123` in `apps/openbao/values.yaml`):
```sh
kubectl create ns openbao
kubectl -n openbao create secret generic openbao-unseal-key --from-file=unseal.key=<file with the key, mode 600>
```
Then `kubectl -n openbao get pods` (`openbao-0` Running, sealed=false thanks to the static seal, uninitialised).

## 6. **OWNER:** raft snapshot, restore, unseal
Details and recovery: [openbao](runbooks/openbao.md).
1. On the OLD cluster (read-only action, the last access to it): `kubectl -n openbao port-forward svc/openbao 8200:8200`; `export BAO_ADDR=http://localhost:8200`; `bao login -method=oidc`; `bao operator raft snapshot save ~/openbao-old.snap`; `chmod 600 ~/openbao-old.snap`.
2. On the NEW cluster: `kubectl -n openbao port-forward svc/openbao 8200:8200`; `bao operator init -recovery-shares=1 -recovery-threshold=1` (note the recovery key and root token, then they are superseded by the restore); `bao login <root>`; `bao operator raft snapshot restore -force ~/openbao-old.snap`.
3. If it shows sealed: `kubectl -n openbao delete pod openbao-0` (auto-unseals with the mounted key). Check `bao status`, `bao kv list secret/cluster`.
4. Fix Kubernetes auth for this cluster: `bao write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc`.
5. Delete `~/openbao-old.snap`. Use the OLD recovery key for any later `generate-root`.
New keys that did not exist before (**OWNER**, stdin/files): `cluster/cloudflare/tunnel-controller` ([dns](runbooks/dns.md)), `cluster/cnpg/s3` ([cnpg](runbooks/cnpg.md), can wait).

## 7. ESO and the ClusterSecretStore, then everything else
Apply the full GitRepo (all paths; Fleet orders by `dependsOn`):
```sh
kubectl apply -f fleet/gitrepo.yaml
kubectl -n fleet-local get bundles                 # wait for the external-secrets bundles
kubectl get clustersecretstore openbao             # Valid
kubectl get externalsecrets -A                     # SecretSynced (the ones whose OpenBao keys exist)
```
Then, in the order Fleet brings them up (watch `kubectl -n fleet-local get bundles`):
1. **tunnel controller** (`apps/tunnel-controller`): needs `cluster/cloudflare/tunnel-controller`. `kubectl -n cloudflare-tunnel get pods` (controller + connector). It creates the tunnel `k3s-platform`. No hostname moves by itself: every Ingress carries `disable-dns-management: "true"` until its cutover PR ([dns](runbooks/dns.md)), so the old cluster keeps serving.
2. **cert-manager, CNPG operator, barman plugin**, then **Wiki.js** (`apps/wikijs`, with its CNPG Cluster `wiki-db`). Wiki.js settings live in its database (Entra login, git sync to `KiCadAIPlayground/wiki`): configure in the admin UI, until `scripts/wiki-bootstrap.sh` (docs-tooling PR) exists.
3. **MCP gateway** (`agentgateway-crds`, `agentgateway`, `mcp-gateway`, `mcp-rancher`), **Part-DB**, **Homarr**, **NetBox**, **Logseq**, **monitoring/Loki/Alloy**, reloader, token-rotation (suspended).
4. Move hostnames per app (PR removing the annotation, [dns](runbooks/dns.md)), check SSO login, then the next.
5. **OWNER**, once, after the first CNPG backups are wanted: create the bucket and `cluster/cnpg/s3`, enable the backup files ([cnpg](runbooks/cnpg.md)).

## 7b. Docs platform (after Wiki.js and the MCP gateway are up)
Details: [docs-platform](runbooks/docs-platform.md). In this order:
1. **Wiki.js** (`apps/wikijs`, step 7.2) is running and its admin exists.
2. **`scripts/wiki-bootstrap.sh`** (**OWNER**, dry run first, then `--apply --import-all`): Entra login, git sync with `KiCadAIPlayground/wiki`, MCP on, read-only bot token into OpenBao `cluster/mcp/wiki`. Until that key exists the gateway target `wiki` is skipped (`FailOpen`).
3. **docs-site, kroki, architecture, landscape** (plus `d2`, `likec4`): already in `fleet/gitrepo.yaml`. Needs OpenBao `cluster/docs-site/git` (read token), `cluster/d2/wiki-token`; first-party images from CI (digests pinned after the first push). `kubectl -n fleet-local get bundles`, then check the Ingresses.
4. **`scripts/wiki-scope.sh <scope> <prefix> --apply`** (**OWNER**) for each scoped write credential; add the printed `wiki-<scope>` target and ExternalSecret to `apps/mcp-gateway` by PR.
5. Entra app roles for the gateway: `scripts/entra-roles.sh` (dry run; `--apply` after OK) adds `mcp.likec4`, `mcp.wiki.write`.

**Cloudflare Access apps (Entra), OWNER**, one per hostname, otherwise the site is public: `site.gedicke.dev`, `zensical.gedicke.dev`, `landscape.gedicke.dev`, `architecture.gedicke.dev`, `kroki.gedicke.dev`. Open question (test in W2): Wiki.js draws `kroki` blocks as an `<img>` loaded by the reader's browser from `kroki.gedicke.dev`. A reader who has not opened `kroki.gedicke.dev` has no Access session cookie and the image request may be redirected to the login page instead of loading. If so: open it once per browser, or give `kroki.` a bypass policy limited to the render paths (it has no write side and no egress).

## 8. Done when
All Fleet bundles Ready; `kubectl get externalsecrets -A` all `SecretSynced`; `kubectl top nodes` works; every hostname answers with SSO on the new cluster; a burst test pod starts a node and it returns to 0; CNPG backups `completed`; old cluster retired (separate, irreversible, owner-approved).

## Memory budget (CPX42, 16 GB; requests / limits in Mi, summed from the rendered manifests)

| Bundle | Request | Limit |
|---|---|---|
| agentgateway | 128 | 256 |
| alloy | 128 | 320 |
| cert-manager | 144 | 416 |
| cnpg | 128 | 256 |
| cnpg-barman-plugin | 32 | 128 |
| homarr | 256 | 768 |
| external-secrets | 128 | 448 |
| logseq | 1184 | 3712 |
| loki | 384 | 512 |
| mcp-rancher | 64 | 256 |
| monitoring | 1264 | 2880 |
| netbox | 1088 | 2304 |
| openbao | 128 | 512 |
| partdb | 0 | 0 |
| reloader | 64 | 256 |
| tunnel-controller | 64 | 128 |
| wikijs | 640 | 1536 |
| mcp-gateway proxy (AgentgatewayParameters) | 64 | 256 |
| tunnel connector pods (runtime Deployment) | 48 | 128 |
| **Total bundles** | **about 5800 (5.7 GiB)** | **about 14600 (14.3 GiB)** |

Not counted: Rancher, Fleet agent and kube-system (about 2 GiB real, Rancher has no limits set). Requests fit the node; limits overcommit once Rancher is added, which is normal. Expected real use: about 6-8 GiB.
