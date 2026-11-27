# k3s-platform

GitOps repo of the team's platform cluster: a small always-on k3s master on Hetzner (AlmaLinux 9, CPX42, Helsinki) with autoscaled burst pools for heavy or short-lived work (desktop streaming, Claude runner sessions). Provisioned with [hetzner-k3s](https://github.com/vitobotta/hetzner-k3s), deployed with Rancher's Fleet from this repo. It replaces the single-node cluster managed from `k3s-cluster` (now the archive); only OpenBao's data migrates, via a raft snapshot.

## Why a new repo
- A fresh cluster on AlmaLinux with public IPv4+IPv6, an autoscaling burst path, and `hcloud-retain` volumes that survive deletes.
- **DNS from YAML from day one**: the hostname lives in each app's `Ingress`; a tunnel ingress controller creates routes and records ([docs/runbooks/dns.md](docs/runbooks/dns.md)).
- **PostgreSQL as a platform** (CloudNativePG, pgvector available, S3 backups) instead of a database per chart.
- Docs live in Wiki.js, built from the `wiki` repo (docs tooling arrives in its own PR).

## Contents
| Path | What |
|---|---|
| `cluster/cluster_config.yaml`, `test_config.yaml` | hetzner-k3s configs: real cluster and a throwaway `k3s-test` |
| `fleet/gitrepo.yaml` | Fleet GitRepo with the bundle paths |
| `apps/` | external-secrets (+config), openbao, cert-manager, cnpg (+barman plugin), tunnel-controller, wikijs, agentgateway (+crds), mcp-gateway, mcp-rancher, partdb, homarr, netbox, logseq, monitoring, loki, alloy, reloader, token-rotation, storageclass |
| `scripts/` | owner-run, dry-run by default; `verify.sh` runs the offline checks |
| `docs/bootstrap.md` | exact order on a fresh cluster, owner actions marked |
| `docs/runbooks/` | fleet, openbao, tokens, identity, mcp-gateway, partdb, netbox, logseq, monitoring, cnpg, dns |

Not here on purpose: KiCad (deferred), the old `cloudflared` bundle (replaced by the tunnel controller), a metrics-server bundle (hetzner-k3s addon).

## Plan topics
Decisions, workstreams and the "Atlas-ready" rule for every service are in the approved plan (owner's Claude plans, "new platform cluster on AlmaLinux"): repo and cluster (W1), test cluster (W2), real cluster (W3), DNS from YAML (W4), self-hosted Claude environments (W5, later PR), docs (W6-W11), CloudNativePG (W10). Start with [HANDOVER.md](HANDOVER.md).

## Conventions
Pinned versions, ClusterIP only (never `LoadBalancer`), secrets only via OpenBao + External Secrets, no commit/push without the owner's OK. Details: [CLAUDE.md](CLAUDE.md).
