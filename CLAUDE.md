# k3s-platform: notes for Claude Code

Read first: [HANDOVER.md](HANDOVER.md) (state, next steps), [docs/bootstrap.md](docs/bootstrap.md) (order on a fresh cluster), then [docs/runbooks/](docs/runbooks/README.md). This is the GitOps repo of the **new** platform cluster `k3s-platform` (AlmaLinux 9, Hetzner, hetzner-k3s + Rancher/Fleet). The old cluster (`k3s-cluster`) is retired: do not touch it, except read-only steps the owner explicitly runs (OpenBao snapshot).

## Essentials
- `export KUBECONFIG=$PWD/cluster/kubeconfig` before any kubectl or helm call (the test cluster uses `cluster/kubeconfig-test`). Without it, kubectl may hit a local Rancher Desktop. The API is reachable over Tailscale only.
- GitOps: Fleet deploys `apps/*` (paths listed in `fleet/gitrepo.yaml`) from `main`. Change the repo, open a PR, merge. Don't `kubectl apply` app resources by hand except for documented bootstrap steps.
- Before a PR: `scripts/verify.sh` (helm template of every chart with its values, kustomize of every overlay, YAML parse, secret grep, `bash -n`). No cluster needed.
- Secrets: OpenBao + External Secrets only. Never print, commit or echo secret values. Pass them via stdin or files with mode 600. **No secrets in chat.** No Secret manifests with data in git.
- **D-23: there is no OpenBao MCP.** The owner reads secrets; Claude only writes new app secrets (values via stdin) with the `claude-operator` role and cannot read any back.
- Never create a `LoadBalancer` Service: the Hetzner CCM turns it into a paid load balancer. Web apps get an `Ingress` with `ingressClassName: cloudflare-tunnel` and their hostname ([docs/runbooks/dns.md](docs/runbooks/dns.md)). New Ingresses carry the `disable-dns-management: "true"` annotation until the owner OKs the hostname cutover.
- Every PVC / CNPG Cluster names `storageClassName: hcloud-retain` explicitly. Retain volumes survive deleting an app: deleting for real means deleting the Hetzner volume too (owner OK).
- Pin exact, latest-stable versions, images by tag plus digest where possible. Check a CRD with `kubectl explain` before trusting docs: upstream docs often run ahead of the pinned release.
- ConfigMap-driven Deployments (apps whose config is a ConfigMap): bump the `config-rev` annotation in the pod template when the ConfigMap changes, or the pod does not restart.
- Postgres is CloudNativePG (`apps/cnpg`, one `Cluster` per app in the app's bundle). No new Postgres StatefulSets.
- "Atlas-ready" rule for every service: Entra SSO with app roles, an API or MCP behind the gateway, stable IDs/hostnames and consistent slugs (app = namespace = OpenBao path = hostname), a runbook.
- Do not use `kubectl create secret` with literal values, and do not paste tokens into commands; use `--from-file` of a 600 file or stdin.
- In zsh, avoid `[0]` in unquoted kubectl/az arguments (glob expansion); use jsonpath or quote it.

## Working rules (owner)
- **No commit and no push without the owner's OK.** Show what changed, stop, ask. Never merge a PR yourself.
- **Ask before anything that costs money or touches an outside system:** Hetzner servers/volumes/Object Storage, Cloudflare (tokens, tunnel, DNS), Entra, Tailscale, GitHub org settings, Team admin settings, OpenBao root actions, deleting anything. Dry-run first (all scripts default to dry-run; `--apply` only after OK).
- Prefer rebuild over adopting or hand-fixing a cluster while nothing is production.
- Commit messages end with the co-author line the session requires; PR bodies end with the Claude Code line.

## Layout
- `cluster/`: hetzner-k3s configs (`cluster_config.yaml` real, `test_config.yaml` throwaway). No secrets, keys by path only.
- `fleet/gitrepo.yaml`: the one GitRepo; applied by hand at bootstrap.
- `apps/<name>/`: one Fleet bundle each (`fleet.yaml`, values, overlay).
- `scripts/`: owner-run helpers, dry-run by default (`entra-roles.sh`, `tokens/*`, `bao-*.sh`, `verify.sh`).
- `docs/`: `bootstrap.md` and `runbooks/`.
- Owned by the docs-tooling work (separate PR): `scripts/wiki-*.sh`, `apps/docs-site`, `apps/d2`, `apps/likec4`, `apps/landscape`, `architecture/`, `landscape/`.
