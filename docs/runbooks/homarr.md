# Homarr (homarr.gedicke.dev)

Homarr v2.14.0 (chart `oci://ghcr.io/homarr-labs/charts/homarr` 8.44.0, image pinned by digest), namespace `homarr`, replaces Dashy. **Target state (being rolled out): Homarr moves from `homarr.gedicke.dev` to https://home.gedicke.dev and is the start page with all services; Dashy is retired and `apps/dashy` is removed.** The text below still says `homarr.` where the move has not happened yet; the OIDC redirect URI in Entra changes with the hostname. Bundle `apps/homarr`; a merge to `main` is a deploy ([fleet](fleet.md)).

## Design
- **SQLite on a PVC** (10 Gi `hcloud-retain`, single replica, strategy `Recreate`). The chart supports Postgres via `DB_URL`, but boards are a few KB; a CNPG Cluster plus backup wiring would be more to run than the data is worth. The volume survives deleting the app.
- **Config lives in Homarr's DB, not git.** This is a trade-off against Dashy, whose tiles were in `dashy.yaml`: edits are done in the UI, no PR, no review, and a lost volume means lost boards. Back up by exporting: Management > Tools > Import/Export (boards as JSON), keep the file in the wiki repo or a private place; export again after bigger edits. Integration secrets inside the DB are encrypted with `SECRET_ENCRYPTION_KEY`: **losing that key makes them unreadable**, so keep a copy of it in your password manager.
- **Secrets** from OpenBao via ExternalSecrets (ClusterSecretStore `openbao`): `cluster/homarr/app` (`encryption_key`, 64 hex chars) and `cluster/homarr/oidc` (`client_id`, `client_secret`). Policy `eso-homarr`, role `eso-homarr` (`scripts/bao-apply-policies.sh`, `scripts/bao-k8s-roles.sh`).
- **SSO**: `AUTH_PROVIDERS=oidc,credentials`, issuer `https://login.microsoftonline.com/e32ddde1-023a-4b9b-8224-04d7968fc9d1/v2.0`, scopes `openid email profile`, `AUTH_OIDC_GROUPS_ATTRIBUTE=roles`. Callback (redirect URI): `https://homarr.gedicke.dev/api/auth/callback/oidc`. Entra app roles `homarr.admin` / `homarr.user` arrive in the `roles` claim and are matched **by name** to Homarr groups, so create groups named exactly `homarr.admin` (admin permissions) and `homarr.user` (view permissions) in Management > Users > Groups. Membership is synced at every login.
- **Credentials login stays as break-glass** (local admin created in the onboarding wizard, password in the password manager). Once SSO admin works you may set `AUTH_PROVIDERS: oidc` by PR.
- The container starts as root (nginx + node); only privilege escalation is blocked. Non-root needs `PUID`/`PGID` plus volume ownership, untested here.
- Ingress carries `disable-dns-management: "true"` until the hostname cutover ([dns](dns.md)). **Dashy must stay serving until then**; its Ingress for the same host is gone with this PR, so merge this one together with the cutover, or accept that the tunnel route for `home.` points at Homarr while DNS still points to the old cluster.

## SELinux
Homarr and its bootstrap Job share the data PVC, so both set `seLinuxOptions.level: s0:c312,c947` (`values.yaml`, `overlay/bootstrap.yaml`). See [README](README.md#selinux-and-shared-rwo-volumes).

## Owner steps (order matters)
1. `scripts/bao-apply-policies.sh --apply` and `scripts/bao-k8s-roles.sh --apply` (dry run first).
2. Entra: `scripts/entra-app-homarr.sh` (dry run), then `--apply`. Creates "Homarr (k3s)", redirect above, roles, assignment required, 12-month secret written to OpenBao over stdin (expires in 12 months: rotate with `scripts/tokens/entra.sh`). Then assign yourself and `pcb-team` (group assignment needs P1, see [identity](identity.md)) to `homarr.user`, yourself to `homarr.admin`, in the portal (Enterprise applications > Homarr (k3s) > Users and groups) or like `scripts/entra-roles.sh --assign`.
3. Encryption key, never printed:
   `openssl rand -hex 32 | bao kv put -mount=secret cluster/homarr/app encryption_key=-`
   then copy it from the OpenBao UI into the password manager.
4. Merge the PR, check `kubectl -n homarr get externalsecret,pods,pvc,ingress`.
5. First visit: onboarding wizard creates the local break-glass admin; create groups `homarr.admin` and `homarr.user`; log out and sign in with Microsoft.
6. Recreate the boards (below), then export them.

## Tiles of the start page (from Dashy, plus all services)
Public section (visible without login: give the `everyone`/guest view permission on this board):
- [ ] D2 playground: https://d2.gedicke.dev ([d2-playground](d2-playground.md); Cloudflare Access `pcb-team`)
- [ ] Part-DB: https://partdb.gedicke.dev (ping `http://partdb.partdb.svc.cluster.local`, 302 ok)
- [ ] KiCad plugins (PCM): https://github.com/KiCadAIPlayground/kicad-pcm (add https://pcm.gedicke.dev/repository.json in KiCad's Plugin and Content Manager)

Team (logged in):
- [ ] Wiki (Wiki.js): https://docs.gedicke.dev (ping `http://wiki.docs.svc.cluster.local/_live`)
- [ ] NetBox: https://netbox.gedicke.dev (ping `http://netbox.netbox.svc.cluster.local/login/`)
- [ ] MCP gateway: https://github.com/KiCadAIPlayground/claude-plugins, plugin `pcb-team@kicadai` or https://mcp.gedicke.dev/team/mcp (ping `http://mcp-gateway.mcp.svc.cluster.local/team/mcp`, 401 ok)
- [ ] MCP catalog: https://apic-k3s.portal.swedencentral.azure-apicenter.ms
- [ ] Rancher: https://rancher.gedicke.dev (ping `http://rancher.cattle-system.svc.cluster.local/healthz`)

Install (VS Code and Insiders; same three links each, schemes `vscode://` and `vscode-insiders://`; Homarr may refuse non-http link schemes, then put them in a Markdown/iframe widget):
- [ ] Claude Code pcb-team: `vscode://anthropic.claude-code/install-plugin?plugin=pcb-team&marketplace=KiCadAIPlayground%2Fclaude-plugins`
- [ ] MCP gateway: `vscode:mcp/install?%7B%22name%22%3A%22k3s%22%2C%22type%22%3A%22http%22%2C%22url%22%3A%22https%3A//mcp.gedicke.dev/team/mcp%22%7D`
- [ ] Part-DB MCP: `vscode:mcp/install?%7B%22name%22%3A%22partdb%22%2C%22type%22%3A%22http%22%2C%22url%22%3A%22https%3A//partdb.gedicke.dev/mcp%22%7D`

Admin (Tailscale + port-forward; admin-only):
- [ ] OpenBao: http://localhost:8200/ui/ (first `kubectl -n openbao port-forward svc/openbao 8200:8200`, OIDC login k3s-admins; ping `http://openbao.openbao.svc:8200/v1/sys/health`)
- [ ] Grafana: https://grafana.gedicke.dev (ping `http://kps-grafana.monitoring.svc.cluster.local/api/health`)
- [ ] MCP gateway admin: http://localhost:15000/ui/ (first `kubectl -n mcp port-forward deploy/mcp-gateway 15000:15000`)
- [ ] New: Homarr itself, Logseq (https://notes.gedicke.dev) if wanted.
