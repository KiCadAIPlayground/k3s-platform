# Handover

## State (2026-11-27)
**Scaffold only. Nothing is deployed.** No cluster exists yet; no server, volume, tunnel or DNS record was created from this repo. The repo contains the cluster configs, the Fleet bundles ported from the old cluster (NetBox, Logseq and monitoring from its open PRs), the new CloudNativePG and tunnel-controller bundles, scripts and runbooks. Offline checks pass (`scripts/verify.sh`); nothing has run against a real cluster.

## Next steps (owner decides each, see [docs/bootstrap.md](docs/bootstrap.md))
1. Review and merge the scaffold PR.
2. OK for the throwaway test cluster `k3s-test` (cents per hour): Hetzner token, ephemeral Tailscale key. Run the checklist in bootstrap step 0; findings flow back into this repo.
3. OK for the real cluster (CPX42, EUR 58.99/month): `hetzner-k3s create`, Rancher, Fleet, OpenBao snapshot restore, tunnel controller, Wiki.js, the rest, hostname by hostname.
4. Later: CNPG S3 backups (needs the bucket), the docs-tooling PR, self-hosted Claude environments (W5), retiring the old cluster (last, irreversible).

## Open points
- KiCad is back (apps/kicad): gateway targets `kicad`/`pcbtools` are live; token-rotation has its targets again (`cluster/mcp/kicad`, `cluster/mcp/krt`) but the CronJob is still suspended.
- Several things are only provable on a cluster: tunnel controller behaviour, CNPG on AlmaLinux/SELinux, barman backup and restore, the Selkies pod under SELinux, burst autoscaling. They are the test-cluster checklist.
- NetBox group-to-role mapping, Alertmanager receivers, Rancher MCP read-only user: carried over from the old repo, still open.
- Names to confirm: Entra group `grp-app-partdb-admin` and app role `partdb.admin` for Philip (placeholders, see `docs/runbooks/identity.md`).

## Working rules
No commit or push without the owner's OK. Ask before cost or outside-system actions. No secrets in chat. No OpenBao MCP (D-23). See [CLAUDE.md](CLAUDE.md).
