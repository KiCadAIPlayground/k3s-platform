# KiCad desktop

KiCad 10 in the browser (Selkies desktop) at https://kicad.gedicke.dev. Bundle `apps/kicad`, namespace `kicad`. One shared session for the team.

- **What runs** (all on the burst pool, `workload=burst`: the master has no memory headroom):
  - Deployment `kicad`: the desktop (image `ghcr.io/kicadaiplayground/kicad-desktop`, built in `KiCadAIPlayground/kicad-desktop-image`) plus the `kicad-mcp` sidecar (`ghcr.io/kicadaiplayground/kicad-mcp`, port 3334).
  - Deployment `krt-mcp`: pcb-tools MCP (KiCadRoutingTools and kicad-happy scripts, port 3335). Own Deployment so a change does not restart the desktop. It picks up project repos, and `project_publish` opens a PR.
  - Job `kicad-apps-N`: one-shot install of curated desktop apps (`apps-setup.sh`). Jobs are immutable: bump the number in the name to re-run.
- **Storage:** PVC `kicad-config` (30 Gi, `hcloud-retain`) is the desktop user's home: KiCad settings, PCM packages, projects under `/config/projects`. Projects belong in git, not only on the volume.
- **Access:** Cloudflare Access app `kicad.gedicke.dev`, group `pcb-team` ([cloudflare-access](cloudflare-access.md)).
- **Gateway:** targets `kicad` and `pcbtools` ([mcp-gateway](mcp-gateway.md)), bearer tokens `secret/cluster/mcp/kicad` and `secret/cluster/mcp/krt`.
- **Secrets (OpenBao via ESO):** `cluster/kicad/git` (deploy key of the project repo), `cluster/github-app` (GitHub App `k3s-pcb`, mounted only in `krt-mcp`), `cluster/kicad/partdb` (read-only Part-DB token for KiCad's HTTP library, user `kicad`).

## SELinux: fixed level on every pod that mounts `kicad-config`
The desktop, `krt-mcp` and the apps Job share the RWO volume, so all three set `seLinuxOptions.level: s0:c271,c828`. Without it, each new pod relabels the volume and the others lose access. Details: [README](README.md#selinux-and-shared-rwo-volumes). A new pod or Job that mounts `kicad-config` must copy the same level.

## Update
Bump the image tags (and digests) in `apps/kicad/kicad.yaml` and `krt-mcp.yaml`; Fleet rolls it out. The desktop restarts, so open sessions end. A new desktop app: edit `apps-setup.sh`, bump the Job name.

## Troubleshooting
- Desktop does not start, or files give `Permission denied` after a Job ran: check the SELinux level above in every pod spec that mounts the PVC.
- No pod for a long time: a burst node must be created (about 1 to 2 minutes). `kubectl -n kicad describe pod` and the autoscaler logs show it.
- A gateway target has no tools: `kubectl -n kicad get pods`, then the sidecar or `krt-mcp` logs. The gateway fails open, so the other targets keep working.

## Libraries (Part-DB + team library)
- `Part-DB` (HTTP library, global sym-lib-table): every team part, with fields (Part-DB ID, MPN, LCSC SPN). Projects made
  from the template place their symbols from it (lib_id `Part-DB:<part>`), so *Update symbols from library* pulls from Part-DB.
- `KiCadAIPlayground` (global sym- and fp-lib-table): the team library [kicad-library](https://github.com/KiCadAIPlayground/kicad-library)
  with our own symbols, footprints and 3D models, under the path variable `KICAD_TEAM_LIB=/config/projects/kicad-library`.
  The krt-mcp pickup clones it (`KRT_PICKUP_EXTRA`), so it needs the GitHub App `k3s-pcb` on the org, like the project repos.
- Both entries are written by the `kicad-settings` init container on every start (idempotent).
