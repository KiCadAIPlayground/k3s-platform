# MCP gateway (agentgateway)

`https://mcp.gedicke.dev/team/mcp` (alias `/mcp`) is the team's single MCP endpoint (R-09; the `pcb-team` plugin uses `/team/mcp`). agentgateway v1.8.1 combines all MCP servers behind it, with tool names prefixed `<target>_`, and handles the Entra login. Verified on the old cluster (M3, 2026-11-24) with the owner's Entra login. On `k3s-platform` it carries the targets below (`kicad` and `pcbtools` are back since KiCad runs again, see [kicad](kicad.md)). Still untested: the claude.ai custom connector, and the non-admin view (needs a second user).

## Endpoints per project type
Besides `/mcp` (alias `/team/mcp`, every target), each project type has its own endpoint with only its targets, so a
client loads fewer tools: `/pcb/mcp` (kicad, pcbtools, partdb, inventree), `/infra/mcp` (rancher, grafana, cloudflare,
github), `/docs/mcp` (wiki, likec4, mslearn), `/me/mcp` (logseq, bitwarden; owner roles). Same Entra login and the same
per-target role conditions and tool rules. `apps/mcp-gateway/mcp-sets.yaml` is **generated** by `scripts/mcp-sets.rb`
from the targets in `gateway.yaml` (the only place a target is defined); the set membership is `SETS` in the script.
After changing a target or a set: run the script, commit both files. `verify.sh` fails if the file is stale or a target
is in no set.
```sh
claude mcp add --transport http k3s-pcb https://mcp.gedicke.dev/pcb/mcp
```

## Targets
| Target | What | Upstream identity / token (OpenBao) |
|---|---|---|
| `mslearn` | Microsoft Learn, remote (`learn.microsoft.com/api/mcp`) | none |
| `wiki` | Wiki.js MCP (`/_mcp`, 19 tools), see the Wiki.js page in the wiki | read-only Wiki.js bot from `scripts/wiki-bootstrap.sh`, `secret/cluster/mcp/wiki`; scoped write targets `wiki-<scope>` come from `scripts/wiki-scope.sh` |
| `partdb` | Part-DB built-in MCP, in-cluster (`partdb.partdb.svc`), see [partdb](partdb.md) | Part-DB user `mcp-bot`, token scope `edit`, `secret/cluster/mcp/partdb` |
| `inventree` | InvenTree plugin `inventree-mcp` (read-only tools), in-cluster, see [inventree](inventree.md) | InvenTree user `bot-readonly` (view only), `secret/cluster/mcp/inventree` |
| `github` | `api.githubcopilot.com/mcp/` | owner's fine-grained token for org `KiCadAIPlayground` (acts as `gedicke-dev`), `secret/cluster/mcp/github` |
| `grafana` | Grafana MCP (`apps/monitoring/overlay/grafana-mcp.yaml`), metrics and logs read-only, only `mcp.grafana` and `mcp.admin` (not `mcp.access`: logs can be sensitive) | Grafana service account token, see [monitoring](monitoring.md) |
| `likec4` | LikeC4 MCP in ns `likec4` (the architecture model), role `mcp.likec4` | none |
| `kicad` | kicad-mcp sidecar of the KiCad desktop (`kicad.kicad.svc:3334`), see [kicad](kicad.md) | bearer, `secret/cluster/mcp/kicad` |
| `pcbtools` | krt-mcp (`krt-mcp.kicad.svc:3335`), see [kicad](kicad.md) | bearer, `secret/cluster/mcp/krt` |
| `logseq` | mcp-logseq next to the Logseq desktop (`logseq-mcp.logseq.svc:3336`), owner roles only (`mcp.logseq`, `mcp.admin`), see [logseq](logseq.md) | bearer in the `logseq-mcp-token` Secret |
| `cloudflare` | Cloudflare's hosted MCP (`mcp.cloudflare.com/mcp`), roles `mcp.cloudflare` / `mcp.admin` | scoped Cloudflare API token, `secret/cluster/mcp/cloudflare` |
| `bitwarden` | `@bitwarden/mcp-server` behind supergateway in ns `mcp` (`apps/mcp-gateway/bitwarden.yaml`), roles `mcp.bitwarden` / `mcp.admin`. Uses a **dedicated Bitwarden account** on vault.bitwarden.eu, meant for a **dedicated** account; **for now it is the owner's own account** (temporary, swap in a dedicated one). Set `replicas: 0` to switch it off | `secret/cluster/mcp/bitwarden` (client_id, client_secret, master_password; pasted in the OpenBao UI). No bearer: a NetworkPolicy admits only the gateway pod |
| `rancher` | rancher-ai-mcp v1.2.0-alpha.6 in ns `mcp` (`apps/mcp-rancher/`), only role `mcp.admin` (`k3s-admins`) | Rancher API key (legacy token `rancher-mcp-<date>`, local admin, 90 days), `RANCHER_URL=https://rancher.cattle-system`, `secret/cluster/mcp/rancher`; see "Rancher key" below |

Upstream tokens are synced by ExternalSecrets: `apps/mcp-gateway/secrets.yaml` (wiki, partdb, github) and `apps/mcp-rancher` (rancher). Writes through the gateway are attributed to the bot or token owner, not to the caller. The MCP backend uses `failureMode: FailOpen`: if one target is down, the others still work.

One endpoint carries all targets; per-project paths are optional (R-09.2). Part-DB is also reachable directly per person (D-22 revised).

## Admin UI (read-only)
agentgateway serves a read-only UI on port 15000. Changes only via git (`apps/mcp-gateway/gateway.yaml`, D-13).
Browser: https://agentgateway.gedicke.dev/ui/ (Cloudflare Access, `k3s-admins` only; `apps/mcp-gateway/admin-ui.yaml`,
`adminAddr` set via `rawConfig` in AgentgatewayParameters). The admin port has no login and its config dump contains
upstream tokens: never give it a hostname without Access. Without the browser route:
```sh
kubectl -n mcp port-forward deploy/mcp-gateway 15000:15000
# http://localhost:15000/ui/   and   http://localhost:15000/config_dump
```

## Pieces
| What | Where |
|---|---|
| Gateway API CRDs v1.6.3, **experimental** channel | applied by hand (bootstrap, below) |
| agentgateway CRDs + controller (Helm, OCI) | `apps/agentgateway-crds`, `apps/agentgateway` -> ns `agentgateway-system` |
| Gateway `mcp-gateway` (ClusterIP), HTTPRoute `mcp`, backends, policy | `apps/mcp-gateway/gateway.yaml` -> ns `mcp` |
| Hostname `mcp.gedicke.dev` -> `http://mcp-gateway.mcp.svc:80`: Ingress `mcp-gateway`, class `cloudflare-tunnel` | `apps/mcp-gateway/ingress.yaml` ([dns](dns.md)) |

No Cloudflare Access in front of `mcp.` (D-13): the gateway authenticates itself.

The Gateway Service must stay `ClusterIP` (AgentgatewayParameters `internal-gateway`). With the default `LoadBalancer` type, the Hetzner CCM would create a paid Hetzner load balancer.

## Bootstrap (once, or after a cluster rebuild)
```sh
kubectl apply --server-side --force-conflicts -f https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/experimental-install.yaml
```

## Entra app "MCP Gateway (k3s)"
- appId: `~/.config/entra-mcp-appid`, also in `gateway.yaml`. It is not a secret: the app is a **public client** and has no secret.
- Redirects:
  - Mobile/desktop: `http://localhost:8080/callback` for Claude Code. Entra ignores the port on loopback, but the path must match.
  - Mobile/desktop: `http://localhost:6274/oauth/callback` for MCP Inspector.
  - Mobile/desktop: `http://127.0.0.1:33418` and `http://127.0.0.1:33418/` (both spellings needed) for VS Code's built-in MCP client, plus Web `https://vscode.dev/redirect`. Verified 2026-11-24. A new redirect takes a minute or two to apply in Entra (AADSTS50011 meanwhile).
  - Web: `https://claude.ai/api/mcp/auth_callback` and `https://claude.com/api/mcp/auth_callback` for claude.ai connectors. **Untested.**
- Expose an API: `api://<appId>`, scope `mcp_access`. Access tokens are v2 (`requestedAccessTokenVersion: 2`); v1 tokens fail the issuer check with a 401.
- App roles (assignment required):
  - `mcp.access`, assigned to group `pcb-team`;
  - `mcp.admin`, assigned to group `k3s-admins`, for the `rancher` target.
  - Route authorization accepts any `mcp.*` role (403 without one).
  - Fine-grained roles `mcp.<target>` and `mcp.<target>.write` are being introduced, see [identity](identity.md). Until migrated, each target also accepts the coarse `mcp.access` / `mcp.admin` (compat, marked TODO in `gateway.yaml`). Create them with `scripts/entra-roles.sh` (dry-run by default).
- "Assignment required": on. Anyone not assigned can't get a token at all.
- Admin consent for `mcp_access` is granted, so team members don't see a consent screen.

Add a person: put them in `pcb-team` (or `k3s-admins`), nothing else.

## Per-target visibility and tool filtering
- A per-target `condition` (CEL) hides a whole target per caller, e.g. `'"mcp.admin" in jwt.roles'` on `rancher`. Callers without the role don't see its tools at all.
- MCP authorization (CEL on the tool name) can allow or deny single tools of a target: policy `mcp-tool-authz` (`backend.mcp.authorization`, variables `mcp.tool.target` / `mcp.tool.name`) lets Part-DB write tools through only with `mcp.partdb.write` (or the compat roles).

## Connect a client
- Claude Code: `claude mcp add --transport http k3s https://mcp.gedicke.dev/team/mcp`, then `/mcp` -> authenticate (verified end to end). The gateway answers dynamic client registration with the Entra appId, so no client ID is needed. Teams normally get this through the `pcb-team` plugin, see the `claude-plugins` repo.
- VS Code / Insiders (built-in MCP, Copilot agent mode): install link on the Homarr board, or `MCP: Add Server` -> HTTP -> the URL. Verified. The links go on the Homarr board.
- claude.ai: Settings -> Connectors -> Add custom connector -> `https://mcp.gedicke.dev/team/mcp`. **Untested.**

## Checks
```sh
curl -si -X POST https://mcp.gedicke.dev/mcp -H 'Content-Type: application/json' -d '{}' | grep -iE '^HTTP|www-auth'   # 401 + resource_metadata
curl -s https://mcp.gedicke.dev/.well-known/oauth-protected-resource/mcp
curl -s https://mcp.gedicke.dev/.well-known/oauth-authorization-server/mcp
curl -s https://mcp.gedicke.dev/.well-known/oauth-protected-resource/team/mcp   # alias, verified
kubectl -n mcp get gateway,httproute,agentgatewaybackend,agentgatewaypolicy
kubectl -n mcp logs deploy/mcp-gateway
```

## Add an MCP server
Add a target to `AgentgatewayBackend/mcp-backend` in `gateway.yaml`. The backend has `failureMode: FailOpen`: a target that is down or misconfigured does not break the endpoint, it just has no tools, so always check `tools/list` for the new `<target>_` prefix after deploy.
- In-cluster, streamable HTTP: `static: {host: <svc>.<ns>.svc.cluster.local, port: <port>}`. The path defaults to `/mcp`.
- Remote HTTPS: also set `path` and `policies.tls.sni`, like the `mslearn` target.
- Add the path to the HTTPRoute matches only if you want a new endpoint (the existing `/mcp` and `/team/mcp` already carry every target).

### Target that needs a secret (upstream token or header)
1. Put the value in OpenBao `secret/cluster/mcp/<name>` (from a mode-600 file via stdin, never in chat), see [openbao](openbao.md).
2. Add an `ExternalSecret` in `apps/mcp-<name>/` that creates a Secret (e.g. `rancher-mcp-token`).
3. On the target in `mcp-backend`, set `static.policies.auth.secretRef: {name: <secret>, key: <key>}` and, if the server wants a header other than `Authorization: Bearer`, `location.header.name` (`rancher`: `R_token`). See the `rancher` target in `apps/mcp-gateway/gateway.yaml`.
4. Add a per-target `condition` if only some callers should see it. For a new `apps/mcp-<name>` bundle add its path to `fleet/gitrepo.yaml`; ExternalSecrets for a plain upstream token can go in `apps/mcp-gateway/secrets.yaml`.
5. PR, merge, Fleet deploys. Check with `kubectl -n mcp get pods` and a `tools/list` as a permitted and a non-permitted user.

### rancher-mcp: the Rancher key and the `R_token` header
- agentgateway sends a secret as `<prefix><token>` and the default prefix is `Bearer `. rancher-mcp wants the bare API key in `R_token`, so the target sets `prefix: " "` (one space). The CRD rejects an empty prefix, and Go's HTTP server trims the leading space. This is a shortcut (comment in `gateway.yaml`): if it breaks, strip `Bearer ` in our rancher-ai-mcp fork (`internal/middleware/oauth.go`) instead.
- The key is a Rancher legacy token named `rancher-mcp-<date>`, user local admin, TTL 90 days (current one expires about 2027-03-01). It lives in OpenBao `secret/cluster/mcp/rancher`; ESO syncs it to the Secret `mcp/rancher-mcp-token`.
- Rotate: create a new API key in Rancher (account menu, API Keys), write it to `secret/cluster/mcp/rancher` (from a mode-600 file, never in chat), then **restart `deploy/rancher-mcp` in ns `mcp`** (`kubectl -n mcp rollout restart deploy/rancher-mcp`). The gateway keeps upstream sessions open, so without the restart it keeps using the old key. Delete the old key in Rancher afterwards. Also in [tokens](tokens.md) (#26).

### rancher-mcp: bump the image
Upstream (`rancher/rancher-ai-mcp`) publishes images only to Rancher's private Prime registry, so we build from our fork.
1. Sync the fork `KiCadAIPlayground/rancher-ai-mcp` with upstream.
2. Run the workflow `kicadai-image` (manual) with the upstream tag as input. It builds `ghcr.io/kicadaiplayground/rancher-ai-mcp:<tag>`.
3. Check the ghcr package is public (the cluster pulls without a pull secret).
4. Change the pinned tag in `apps/mcp-rancher/`, open a PR, merge. It is still alpha: read the release notes first and re-test tool listing as admin and as a plain team member.

## Metrics, dashboard and the proxy UI
- Prometheus scrapes the controller (ServiceMonitor `agentgateway`, :9092) and the proxy pods in ns `mcp` (PodMonitor
  `agentgateway-proxy`, :15020) since `monitoring.enabled` in `apps/agentgateway/fleet.yaml`; the chart's Grafana dashboard
  comes as ConfigMap `agentgateway-dashboard` (label `grafana_dashboard=1`). Useful series: `agentgateway_mcp_requests_total`,
  `agentgateway_requests_total`, later `agentgateway_gen_ai_client_token_usage` for LLM routes.
- Traces and access logs over OTLP need a collector + Tempo (not deployed); container logs already go to Loki.
- The proxy's own UI lives on its admin port (loopback, no auth, also serves `/quitquitquit`), so it is never exposed:
  `kubectl -n mcp port-forward deploy/mcp-gateway 15000` and open http://localhost:15000/ui (also `/config_dump`).
  In Kubernetes mode the config comes from the controller, so treat the UI as a view; change config in Git.
