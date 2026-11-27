# Logseq (desktop + web app)

Bundle `apps/logseq`, namespace `logseq`. Image repo: `KiCadAIPlayground/logseq-desktop-image` (private).

## Architecture
- Deployment `logseq-desktop` (1 replica, Recreate, PVC `logseq-config` 10 Gi at `/config`), two containers from one image:
  - `logseq`: linuxserver Selkies desktop with the official Logseq 2.0.2 (Electron) started full-screen; browser view on port 3000. The Logseq HTTP API server listens on `127.0.0.1:12315` inside the pod; `logseq-start` writes `:server/*` into `/config/.config/Logseq/configs.edn` on every start (token from `LOGSEQ_API_TOKEN`).
  - `mcp-logseq` (ergut/mcp-logseq 1.10.0, DB mode): Streamable HTTP on `0.0.0.0:3336`, endpoint `/mcp`, bearer `MCP_HTTP_AUTH_TOKEN`, talks to `127.0.0.1:12315`. Needs `--insecure` for the non-loopback plain-HTTP bind: acceptable because the Service is ClusterIP only and TLS ends at Cloudflare in front of the gateway.
- Services (ClusterIP only): `logseq-desktop:3000`, `logseq-mcp:3336`, `logseq-web:80`. Never LoadBalancer.
- Deployment `logseq-web`: upstream `ghcr.io/logseq/logseq-webapp` (nginx, port 80, pinned by digest; upstream only publishes `latest`, built from master, so it may differ from desktop 2.0.2).
- Logseq 2.0 also has a built-in MCP route (`/mcp` on the API server, enabled by the seeding). It only answers `Host: 127.0.0.1:12315`, so it is not usable through a Service without a host rewrite; mcp-logseq is the cluster path.
- ExternalSecret `logseq-app` <- OpenBao `secret/cluster/logseq/app` keys `api_token`, `mcp_token`. The Selkies base needs no password here (Cloudflare Access guards the URL).
- Hostnames (Ingress objects in `logseq.yaml`, class `cloudflare-tunnel`, [dns](dns.md)): `notes.gedicke.dev` -> `logseq-desktop:3000`, `logseq.gedicke.dev` -> `logseq-web:80`.
- PVC `logseq-config` is on `hcloud-retain`. `apps/reloader` runs in this namespace and restarts the desktop when `logseq-app` changes. The desktop is a Selkies stream: on `k3s-platform` the SELinux and burst-node behaviour is a W2 test item (not scheduled on burst nodes yet).

## Owner steps (nothing here is done by the PR)
1. OpenBao: create `secret/cluster/logseq/app` with two random values (>= 16 chars of `[A-Za-z0-9._~-]`), `api_token` and `mcp_token`. Do not paste them anywhere else.
2. GHCR package visibility: the repo is private, so the package `logseq-desktop-image` is private. Either (recommended) make the package public in the package settings (it holds no data, only Logseq and mcp-logseq), or create an imagePullSecret from a read-only PAT (`read:packages`), store it in OpenBao, sync it with an ExternalSecret (type `kubernetes.io/dockerconfigjson`) and add `imagePullSecrets` to the Deployment.
3. Make the GHCR package public (step 2); the image is pinned by digest in `apps/logseq/logseq.yaml` (tag `2.0.2-mcp1.10.0`).
4. The path is already in `fleet/gitrepo.yaml`; merge the PR.
5. DNS: nothing to do, the Ingress objects create the records. Cutover from the old cluster: [dns](dns.md).
6. Cloudflare Access: two applications (notes, logseq), policy owner only.
7. Gateway target for `logseq-mcp.logseq.svc.cluster.local:3336/mcp` with bearer `mcp_token`: separate change in `apps/mcp-gateway`.

## First login and sync
Open https://notes.gedicke.dev, sign in to the Logseq account (Settings, or the account icon; browser OAuth opens in the desktop's own browser flow, finish it there), then create or download the RTC-synced DB graph. Check Settings -> Features -> "HTTP APIs server" is on and shows port 12315. If it is off (config key not honoured by a newer Logseq), switch it on once; the token set in the UI then lives in the PVC and `logseq-start` overwrites it with `api_token` on the next start.

## Checks
`kubectl -n logseq exec deploy/logseq-desktop -c mcp-logseq -- curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $LOGSEQ_API_TOKEN" http://127.0.0.1:12315/` (expect 200 once the graph is open; the API needs a loaded graph for most calls).

## Backups
The graph lives in the PVC (`/config`, local DB) and, once synced, in Logseq's cloud. RTC sync is young (beta/alpha): do not rely on it alone. Periodically export (Logseq: "Export graph", or the API) to a place outside the PVC; a PVC snapshot or a copy of `/config` also works. Rebuilding the pod from scratch means: log in again and re-download the graph.

## Upgrades
Weekly workflow `logseq-update` in the image repo proposes a PR for a newer stable Logseq. After merge, CI pushes a new image: bump the tag and digest in `apps/logseq/logseq.yaml`. A rollout restarts the desktop (open sessions are lost).

## TODO
NetworkPolicies for `logseq`: default deny, allow the tunnel connector (`cloudflare-tunnel`) and the MCP gateway only. Separate PR.
