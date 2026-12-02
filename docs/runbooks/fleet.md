# Fleet (GitOps)

Fleet (part of Rancher) deploys everything listed in [fleet/gitrepo.yaml](../../fleet/gitrepo.yaml) from the `main` branch of this repo to the local cluster. A merge to `main` is a deploy; Fleet polls about every 15 s. Order on a fresh cluster: [bootstrap](../bootstrap.md).

## How it's wired
- GitRepo `fleet-local/k3s-platform`, one path per bundle under `apps/` (each has a `fleet.yaml`). Bundle names are `<gitrepo>-<path with dashes>`, e.g. `k3s-platform-apps-external-secrets`; `dependsOn` uses these names.
- Repo access (the repo is private): read-only deploy key **fleet@k3s-platform** on GitHub (repo, Settings, Deploy keys).
  - Private key: `~/.config/fleet-k3s-platform-deploykey` (mode 600) on the owner's Mac, and in OpenBao at `secret/cluster/fleet/deploykey` (`ssh-privatekey`, `known_hosts`).
  - In the cluster: Secret `fleet-local/fleet-k3s-platform-deploykey` (type `kubernetes.io/ssh-auth`). It is created by hand during bootstrap (ESO does not exist yet) and later taken over by the ExternalSecret of the same name in `apps/external-secrets-config`.
- A GitHub App would avoid the per-repo key (Fleet supports `helmSecretName`/app auth for Helm, but for git over SSH the deploy key is the simple path). Not used.
- Not managed by Fleet: Rancher itself (`apps/rancher/values.yaml`, manual Helm), the GitRepo object (bootstrap), the Gateway API v1.6.3 experimental CRDs ([mcp-gateway](mcp-gateway.md)), and the OpenBao unseal-key Secret ([openbao](openbao.md)). Everything else, including the `Cluster` objects of CloudNativePG ([cnpg](cnpg.md)), is in git.
- No `takeOwnership: true` anywhere: nothing on this cluster was installed by hand first (Rancher is outside Fleet).

## Day to day
- Add an app: folder `apps/<name>/` with a `fleet.yaml` (copy [netbox](netbox.md), which is also the walkthrough), add the path to `fleet/gitrepo.yaml`, merge, then re-apply the GitRepo once: `kubectl apply -f fleet/gitrepo.yaml`.
- Hostname for a web app: an `Ingress` with `ingressClassName: cloudflare-tunnel` in the bundle, nothing else ([dns](dns.md)). Never a `LoadBalancer` Service.
- PVCs: `storageClassName: hcloud-retain` explicitly ([apps/storageclass](../../apps/storageclass/hcloud-retain.yaml)).
- Status: Rancher UI, Continuous Delivery, or `kubectl -n fleet-local get gitrepo k3s-platform` and `kubectl -n fleet-local get bundles`.
- Force a redeploy: `kubectl -n fleet-local patch gitrepo k3s-platform --type merge -p '{"spec":{"forceSyncGeneration":<N+1>}}'`.
- Rotate the deploy key: generate a new key, add it on GitHub as read-only, update OpenBao `cluster/fleet/deploykey` (ESO syncs it), delete the old key on GitHub.
- Offline checks before a PR: `scripts/verify.sh` (helm template of every chart, kustomize of every overlay, YAML parse, secret grep, `bash -n`).

## GitRepo stalled: one failed chart download blocks everything
Fleet renders all bundles of a commit before it updates any. One failed Helm chart download (seen: a GitHub 500 while fetching the cnpg chart) sets `Stalled=True` on the whole GitRepo and **no bundle updates**, even unrelated ones; a merge looks like it did nothing.
- Check: `kubectl -n fleet-local get gitrepo k3s-platform -o yaml` (conditions, message names the chart), `kubectl -n fleet-local get bundles`.
- Fix once the upstream is reachable again: bump `spec.forceSyncGeneration` on the GitRepo (the "Force a redeploy" command above, N+1). Fleet re-renders and the stall clears.
- Not a repo problem: do not revert the merge. Check that the chart URL really works first.

## Fleet and Helm: lessons carried over
- Fleet ignores plain YAML next to a Helm chart. Extra objects (ExternalSecrets, the CNPG `Cluster`) go in an `overlay/` directory referenced by `kustomize.dir`; Fleet applies the overlay on top of the rendered chart.
- A StatefulSet whose `volumeClaimTemplates` change is rejected (immutable). Delete only the StatefulSet and keep its pods and PVCs: `kubectl -n <ns> delete statefulset <name> --cascade=orphan`, then let Fleet recreate it.
- Server-side apply conflicts with a field manager "helm" or "before-first-apply": clear the managers with `kubectl -n <ns> patch <kind>/<name> --type=json -p '[{"op":"replace","path":"/metadata/managedFields","value":[{}]}]'`.
