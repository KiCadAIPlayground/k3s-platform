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

## Pickups and the GitHub App
`krt-mcp` clones the template, `Test-KiCAD` and `kicad-library` (`KRT_PICKUP_EXTRA="Test-KiCAD,kicad-library"` in `apps/kicad/krt-mcp.yaml`) using the GitHub App `k3s-pcb`. **The App is still not installed on the org `KiCadAIPlayground`, so pickups fail with 404** until the owner installs it (org Settings, GitHub Apps; all repos or the project repos plus `kicad-library`).

## Project repos
- Template `KiCadAIPlayground/kicad-project-template`: board profiles, `hardware/tools/partdb.py` (`add`, `footprint`, `datasheets`) and `.claude/settings.json`, which now enables the `pcb-team` plugin instead of five project skills.
- `KiCadAIPlayground/pp-hardware`: PedalPirat boards, 11 boards made from the template. Symbols are linked `Part-DB:<part>` and each board has a Part-DB project.

## Claude skill `pcb-design`
Plugin `pcb-team` 0.3.0 (repo `KiCadAIPlayground/claude-plugins`) ships the skill `pcb-design`: the whole board workflow from requirement to JLCPCB order, Part-DB first (LCSC provider), Octopart as the fallback. The sourcing skills of the `kicad-happy` fork (bom, digikey, mouser, lcsc, element14, jlcpcb, pcbway) are switched off for the model (`disable-model-invocation`), so Claude does not pick them over Part-DB.

## Libraries (Part-DB + team library)
- `Part-DB` (HTTP library, global sym-lib-table): every team part, with fields (Part-DB ID, MPN, LCSC SPN). Projects made
  from the template place their symbols from it (lib_id `Part-DB:<part>`), so *Update symbols from library* pulls from Part-DB.
- `KiCadAIPlayground` (global sym- and fp-lib-table): the team library [kicad-library](https://github.com/KiCadAIPlayground/kicad-library)
  with our own symbols, footprints and 3D models, under the path variable `KICAD_TEAM_LIB=/config/projects/kicad-library`.
  The krt-mcp pickup clones it (`KRT_PICKUP_EXTRA`), so it needs the GitHub App `k3s-pcb` on the org, like the project repos.
- The repo is private; install it on a desktop with its `install.sh`. In the browser KiCad the desktop gets `KICAD_TEAM_LIB` as container env and the global lib-table entries from the init container.
- Part-DB lists the same footprints and symbols for autocomplete ([partdb](partdb.md)).
- Both entries are written by the `kicad-settings` init container on every start (idempotent).

## Claude on the desktop: Remote Control + self-hosted environment
Two background services in the desktop container (`/custom-services.d`, ConfigMap `kicad-claude-services` in
`apps/kicad/kicad.yaml`), both run as the desktop user `abc`. MCP servers for Claude here are in-cluster with tokens
from the env (`/config/projects/.mcp.json`): `kicad`, `pcbtools`, `partdb` (Part-DB user mcp-bot, edit scope).

- **Remote Control (`claude-rc`)**: one long-running `claude remote-control` (name `kicad-desktop`) in
  `/config/projects`, working **live in the files KiCad has open**. It runs as the `claude-me` profile in
  `CLAUDE_RC_PROFILE` (owner: `johannes`) and waits until that profile is logged in. Once: open "Claude Code" on the
  desktop, profile `johannes`, `/login`. Then connect from claude.ai/code or the Claude app (session `kicad-desktop`).
  Team plan: an Owner enables Remote Control in the admin settings.
- **Self-hosted environment (`claude-runner`)**: sessions started in claude.ai/code / the app / `claude --cloud` /
  scheduled tasks in the environment **"KiCad desktop"** run here, one at a time (`--capacity 1`), each in its own
  clone under `/config/sessions` (a session hard-resets its checkout, so never point it at the folders KiCad has
  open). Git via Anthropic's git proxy (the session creator's GitHub connection), results as branch/PR. Own HOME
  `/config/claude-runner` (the runner rewrites git config there). Waits until OpenBao `cluster/kicad/claude-env`
  (`environment_secret`) holds the environment key (Team admin > Cloud environments > create "KiCad desktop").
- **Accepted risks (owner, 2026-12-05):** everyone with desktop access (Cloudflare Access pcb-team) runs as the same
  Linux user, so they can use the owner's logged-in Remote Control profile and read the environment key; any org
  member can dispatch sessions to the environment. Stop either service: set its trigger back (delete the profile's
  `.credentials.json`, or put REPLACE_ME into OpenBao) or remove it from the ConfigMap.
- Logs: `kubectl -n kicad logs deploy/kicad -c kicad | grep -i claude` (s6 prints service output to the container log).
