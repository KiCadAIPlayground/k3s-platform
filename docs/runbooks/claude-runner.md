# Claude Code self-hosted environment (claude-runner)

Bundle `apps/claude-runner`, namespace `claude-runner`. Image repo: `KiCadAIPlayground/claude-runner-image` (README has the security model). Sessions started on claude.ai/code in the chosen environment run as pods here instead of in Anthropic's cloud. Outbound-only: no Ingress, no Service for the orchestrator, no hostname.

## Architecture
- `claude-runner-orchestrator` (1 replica, Recreate, on the master): polls Anthropic over HTTPS with the environment key, runs `hooks/spawn-runner` per work order. It runs no user code. Image by digest in `apps/claude-runner/claude-runner.yaml` (`RUNNER_IMAGE` for the runner image too). `terminationGracePeriodSeconds: 100` (drain 70 s, runner needs 80 s).
- The key comes from ExternalSecret `claude-runner-env` <- OpenBao `secret/cluster/claude-runner/env`, property `environment_secret`, mounted as a file (`defaultMode 0400`; with `fsGroup` the kubelet makes it 0440 root:10001 so the non-root user can read it) and passed with `--environment-secret-file`.
- RBAC: Role `claude-runner-spawn` in this namespace only: `secrets` create/patch/delete, `jobs` create. Nothing cluster-wide.
- Each session is a Job `claude-runner-<order id>` (hook-rendered: `nodeSelector workload=burst` plus the toleration, so a burst node starts, about 1 min, and goes away after the idle time), non-root, read-only root, no ServiceAccount token. Pod label `app.kubernetes.io/name=claude-runner` is what the NetworkPolicies select. A quota caps the namespace at 10 pods.
- Egress: runner pods are default-deny in and out. Only kube-dns and `egress-proxy:3128` are reachable (`HTTPS_PROXY`/`HTTP_PROXY` set by the hook from the orchestrator's `RUNNER_EGRESS_PROXY`). The squid proxy (`ubuntu/squid`, pinned by digest, no cache, no TLS interception) only tunnels CONNECT to port 443 for: api.anthropic.com, github.com, api.github.com, codeload.github.com, objects.githubusercontent.com, ghcr.io, pkg-containers.githubusercontent.com, pypi.org, files.pythonhosted.org, registry.npmjs.org. Its own egress policy allows DNS and 443 to the internet except RFC1918, 169.254.0.0/16 (cloud metadata), 100.64.0.0/10 (Tailscale) and loopback, so neither the API server nor 169.254.169.254 is reachable from a session. `statsig.anthropic.com` is not needed (the docs list it as not required). To allow another host, edit `squid.conf` (PR).
- Git goes through Anthropic (`--use-anthropic-git-proxy`), so the pod holds no git credential.

- Namespace enforces Pod Security `restricted` (warn/audit too). Orchestrator egress is limited by `orchestrator-egress` (DNS, API server on 6443 in 10/8, 443 to the public internet).
- OpenBao: policy/role `eso-claude-runner` exist, but the ExternalSecret still uses the shared ClusterSecretStore `openbao`, because no per-namespace SecretStore is deployed anywhere yet. **`eso-claude-runner` is unused until the switch-over** ([openbao](openbao.md)); the prepared SecretStore is in `scripts/bao/secretstores/secretstores.yaml`.

## MCP access from a session
A session reaches the MCP gateway ([mcp-gateway](mcp-gateway.md)), so Claude in the runner can use the same tools as a team member. The Entra app "Claude Runner (k3s)" has the app role `mcp.access` on "MCP Gateway (k3s)". ExternalSecret `claude-runner-entra` (OpenBao `cluster/claude-runner/entra`: client id, secret, tenant, scope) is mounted by the spawn hook at `/etc/claude/entra`, and the session turns it into a gateway token with client credentials. `mcp.access` does not cover the owner-only targets (rancher, logseq, cloudflare, bitwarden, grafana).

## Accepted risks
- **Secrets RBAC without `resourceNames`:** work-order Secrets get unpredictable names, so the orchestrator may patch/delete any Secret in this namespace. The namespace holds only the environment key Secret and work orders; a compromised orchestrator could delete them (denial of service) but cannot read them (no `get`/`list`).
- **DNS tunnelling:** runner pods may query kube-dns, which recurses to the internet, so data can leak through DNS names despite the allow-list. Mitigation if it matters: a dedicated resolver (CoreDNS or dnsmasq) that only answers the allow-listed names, with the runner policy pointing at it instead of kube-dns.

## Rollout order for a new orchestrator digest
Digests are pinned to claude-runner-image main b6dd051 (claude 2.1.326, with RUNNER_EGRESS_PROXY). To update: merge an image-repo PR, take both digests from its CI build log (`containerimage.digest` per image), bump them in `claude-runner.yaml`, then merge here.

## Owner steps (once)
1. Team admin settings: allow self-hosted environments. Admin settings > Cloud environments: create the environment and its key (an Owner does this; the key lasts 365 days: calendar the rotation).
2. Store the key without showing it, from a mode-600 file, via stdin (never paste it into chat or a command line):
   `bao kv put secret/cluster/claude-runner/env environment_secret=- < ~/claude-runner-env.key`, then delete the file. (The image README says `secret=-`; this repo's ExternalSecret reads `environment_secret`.)
3. `scripts/bao-apply-policies.sh --apply`, then `scripts/bao-k8s-roles.sh --apply` (adds `eso-claude-runner`).
4. Merge the PR; `kubectl -n claude-runner get externalsecret,pods`. Every dispatcher connects GitHub in claude.ai (the git proxy uses their own connection).

## Things to know
- Sessions consume the **Team organization's** Claude usage. **Any org member can dispatch** a session to this environment (no per-environment access control): treat the namespace as reachable by everybody in the org.
- Upgrades: new digests come from the image repo CI summary; edit the two digests, PR, merge. Running sessions keep their image.
- **The runner rewrites HOME-level git config when `--use-anthropic-git-proxy` is set and snapshots `~/.claude` into its base dir.** Harmless in an ephemeral container with its own emptyDir HOME, destructive on a real host (it wiped `~/.gitconfig` on the Mac once). Never run the runner or orchestrator outside a container or dedicated user.

## Drain and stop
- Stop taking new sessions: `kubectl -n claude-runner scale deploy claude-runner-orchestrator --replicas=0` (SIGTERM drains up to 70 s; running Jobs continue until they finish).
- Kill running sessions: `kubectl -n claude-runner delete jobs -l app.kubernetes.io/name=claude-runner` (the work-order Secrets go with them).
- Emergency cut-off of the internet for sessions: `kubectl -n claude-runner scale deploy egress-proxy --replicas=0`. Fleet restores it on the next sync; to keep it off, suspend the bundle first.
- Revoke the environment key in Team admin if it leaks.
