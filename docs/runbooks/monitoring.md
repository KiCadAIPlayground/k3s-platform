# Monitoring (Prometheus, Grafana, Loki, Alloy) and the Grafana MCP

Status: **scaffold, not deployed** (ported from the reviewed PR #57 of the old repo). Bundles: `apps/monitoring`, `apps/loki`, `apps/alloy` (Fleet, order: monitoring after external-secrets, loki after monitoring, alloy after loki). There is **no `apps/metrics-server` bundle**: `addons.metrics_server.enabled: true` in `cluster/cluster_config.yaml` installs it. Everything is ClusterIP; the only way in is `https://grafana.gedicke.dev` (Ingress, class `cloudflare-tunnel`, [dns](dns.md)) and the gateway target `grafana`. Alloy tolerates the burst taint so logs of burst nodes are shipped too.

This page is first an explainer (what each piece does and why), then the owner steps, then open questions.

## 1. What each piece does

**Two kinds of telemetry.** *Metrics* are numbers over time ("CPU of node = 23 % at 14:02"): small, cheap, good for graphs and alerts. *Logs* are text lines ("partdb: login failed for ..."): large, good for "what happened exactly". Different tools store them.

| Piece | Job | Plain-language picture |
|---|---|---|
| **Prometheus** | Every 60 s it *pulls* (scrapes) `/metrics` from every target (node, kubelet, kube-state-metrics, apps with a ServiceMonitor), stores the numbers in a time-series database on its disk, and evaluates alert rules. Query language: PromQL. | A clerk who walks past every machine each minute and writes the meter readings into a ledger. |
| **Prometheus Operator** | Turns Kubernetes objects (`Prometheus`, `ServiceMonitor`, `PrometheusRule`) into Prometheus config, so an app adds monitoring by shipping a ServiceMonitor. | The clerk's secretary. |
| **node-exporter / kube-state-metrics** | The meters. node-exporter: CPU, RAM, disk, network of the host. kube-state-metrics: object state ("pod X is CrashLooping, deployment Y has 0/1 ready"). | |
| **Alertmanager** | Receives firing alerts from Prometheus, de-duplicates, groups, silences, routes to receivers (mail, Teams, ntfy). **No receiver is configured yet** (TODO), so alerts are visible only in Grafana/Alertmanager UI. | The dispatcher who decides whom to phone. |
| **Grafana** | The window: dashboards and explore for Prometheus and Loki. Entra login, roles from app roles. | |
| **Loki** | Log database. Unlike Elasticsearch it indexes only the *labels* (namespace, pod, app), not the text, so it is small and cheap; text is found by scanning compressed chunks (LogQL). SingleBinary mode: one process, files on a volume. | A filing cabinet with labelled folders. |
| **Alloy** | The agent that collects logs and ships them to Loki (also able to do metrics and traces). **Promtail is end-of-life** (Grafana's own statement), Alloy is its successor. Here: one DaemonSet pod, discovers pods through the Kubernetes API and reads their logs through the API (no host mounts). | The courier who copies each pod's log lines into the cabinet. |
| **Grafana MCP** (`grafana/mcp-grafana`) | Lets an AI client query dashboards, PromQL and LogQL through the gateway. Read-only (`--disable-write` plus a Viewer service account). Gateway target `grafana`, roles `mcp.grafana` or `mcp.admin` only (logs may contain sensitive data, so it is not part of `mcp.access`). | |
| **metrics-server** | Not part of Prometheus: serves the live `metrics.k8s.io` API for `kubectl top`, Rancher's usage graphs and the Rancher MCP. hetzner-k3s starts k3s with `--disable metrics-server` unless `addons.metrics_server.enabled: true`; on this cluster the addon is switched on in the cluster config, so there is no bundle for it. | |
| **Thanos** (not deployed) | Makes Prometheus long-term: a *sidecar* next to Prometheus uploads finished 2-hour blocks to object storage; a *store gateway* serves old blocks back; a *querier* merges live and old data under one PromQL endpoint (Grafana points at the querier); a *compactor* merges and downsamples old blocks and enforces retention. | An archive annex with an archivist, a librarian and a janitor. |

### Diagram

```
                      +--------------------- node k3s-platform-master1 (16 GB) ---------------------+
  Cloudflare Tunnel   |                                                                   |
  grafana.gedicke.dev |   node-exporter   kube-state-metrics   kubelet/cAdvisor  apps     |
  ---------------+    |        |                  |                  |             |       |
                 v    |        +---------- scrape /metrics every 60 s ---------+          |
            +---------+---+                   v                                          |
  browser-> |   Grafana   |<-- PromQL --- Prometheus (15 d, 20 Gi) -- alerts --> Alertmanager
  (Entra)   |  (SSO, 10Gi)|                                          (no receiver yet)   |
            |             |<-- LogQL ---- Loki (14 d, 10 Gi) <-- push -- Alloy (DaemonSet)
            +------^------+                                                  ^          |
                   | Viewer service account                    pod logs via Kubernetes API
            grafana-mcp (read-only, ClusterIP)                                           |
                   ^                                                                     |
        agentgateway target "grafana"  <-- mcp.gedicke.dev (Entra roles mcp.grafana / mcp.admin)
      +------------------------------------------------------------------------------+
   later, off by default:  Prometheus --sidecar--> Hetzner Object Storage <-- Thanos store/compactor/querier
                           Prometheus --remote_write (allow-list)--> Azure Monitor workspace
```

## 2. k3s specifics

k3s runs controller-manager, scheduler, kube-proxy and etcd inside the one k3s process, bound to `127.0.0.1` (etcd metrics are off). The stock ServiceMonitors would be permanently down and their alert rules would fire. So `values.yaml` disables those four monitors **and** their default rules. The apiserver, kubelet, cAdvisor, CoreDNS (hetzner-k3s' own, Service `kube-dns` port 9153), node-exporter and kube-state-metrics are scraped. To get the four back later you need k3s arguments (`kube-controller-manager-arg=bind-address=0.0.0.0` etc., etcd `--etcd-expose-metrics`) in the cluster config and a re-run of `create`; not worth it on one node.

## 3. Memory budget (node: CPX42, 16 GB)

Figures are requests/limits from the values files. The whole-cluster budget is at the end of [bootstrap](../bootstrap.md); this table is the monitoring part only.

| Component | Request | Limit |
|---|---|---|
| Prometheus (+ config reloader 16/64) | 784 Mi | 1600 Mi |
| Prometheus Operator | 64 Mi | 192 Mi |
| Alertmanager | 32 Mi | 128 Mi |
| Grafana (+ 2 sidecars 48/64 each) | 288 Mi | 512 Mi |
| kube-state-metrics | 32 Mi | 128 Mi |
| node-exporter (per node) | 16 Mi | 64 Mi |
| Loki (SingleBinary) | 384 Mi | 512 Mi |
| Alloy (per node, incl. config-reloader 32/64) | 128 Mi | 320 Mi |
| grafana-mcp | 32 Mi | 192 Mi |
| **Total (one node)** | **about 1.75 GiB (1760 Mi)** | **about 3.6 GiB (3648 Mi)** |

Limits are caps, not use: expect roughly 2.0-2.5 GiB real RSS at this scale. If memory gets tight, first measures: scrape interval to 120 s, drop Grafana's datasources sidecar, Loki limit down further, Alloy only for chosen namespaces. Storage: 20 Gi (Prometheus) + 10 Gi (Loki) + 10 Gi (Grafana) on `hcloud-retain` = 3 Hetzner volumes, about EUR 1.50/month (10 Gi minimum each). Optional Thanos (section 5) would add roughly 0.6-1.2 GiB.

Check the real numbers after deployment: `kubectl top pods -n monitoring` and in Grafana: `container_memory_working_set_bytes{namespace="monitoring"}`.

## 4. Owner steps (nothing here was done by the PR)

1. **Entra app "Grafana (k3s)"**: Entra admin center > App registrations > New (single tenant), redirect URI type *Web* `https://grafana.gedicke.dev/login/azuread`; create a client secret; Enterprise application: "Assignment required" on. Add **app roles** (provisional names; the token claim `roles` is what Grafana maps): `GrafanaAdmin`, `Admin`, `Editor`, `Viewer` (Grafana's own names; custom names are ignored by its azuread connector) (allowed member types: Users/Groups). Assign groups to roles (group-based assignment needs Entra P1, see [identity](identity.md)), e.g. `k3s-admins` -> `grafana.admin`, `pcb-team` -> `grafana.viewer`. No matching role = no login (`role_attribute_strict`). Guests: unassigned by default, as for the gateway.
2. **OpenBao** (`secret/` KV v2; never paste values into chat):
   - `cluster/grafana/oidc`: `client_id`, `client_secret`, `tenant_id`
   - `cluster/grafana/admin`: `user` (e.g. `admin`), `password` (break-glass local admin)
   - `cluster/mcp/grafana`: `token` (step 5)
3. **Before merging**: the OpenBao secrets of steps 2 and 5 must exist, otherwise the ExternalSecrets stay unsynced, the Grafana and grafana-mcp pods cannot start and Fleet marks the bundle failed after its 600 s timeout.
4. **DNS**: nothing to do: the Ingress for `grafana.gedicke.dev` is in `apps/monitoring/values.yaml` and the tunnel controller creates route and record ([dns](dns.md)). Open question whether to put a Cloudflare Access app in front like for the wiki (below).
5. **Deploy order**: the paths are already in `fleet/gitrepo.yaml`. Until step 2 is done the Grafana pod will not start (missing Secrets); create them first.
6. **Service account token for the MCP**: in Grafana as admin: Administration > Users and access > Service accounts > Add `grafana-mcp`, role **Viewer** > Add token (set an expiry, e.g. 1 year) > store in OpenBao `cluster/mcp/grafana` key `token`, then `kubectl -n monitoring rollout restart deploy/grafana-mcp` (no reloader in this namespace). Note: Grafana's database is on its PVC; if the volume is lost the token is gone too.
7. **MCP role**: `scripts/entra-roles.sh --apply` adds the role `mcp.grafana` to the gateway app, then `scripts/entra-roles.sh --apply --assign group=<group> role=mcp.grafana`. `mcp.admin` sees the target anyway. Deploy order matters little: the gateway runs `failureMode: FailOpen`.
8. Alertmanager receivers: decide where alerts go and fill `alertmanager.config` (TODO in `values.yaml`).

Verification after deploy: `kubectl -n monitoring get pods`; Grafana > Connections > Data sources shows Prometheus and Loki as "working"; Prometheus > Status > Targets has no red targets; Explore > Loki `{namespace="partdb"}` returns lines; `kubectl top nodes` works.

**Break-glass login.** The Grafana login form is hidden (`disable_login_form: true`, SSO only). The local admin (OpenBao `cluster/grafana/admin`) still works through HTTP basic auth against the API: `kubectl -n monitoring port-forward svc/kps-grafana 3000:80`, then `curl -u admin:<password> http://localhost:3000/api/org`. To get the form back temporarily, set `disable_login_form: false` in `apps/monitoring/values.yaml`, merge, and revert afterwards. Alternative the owner can decide on later: Cloudflare Access in front of the host.

## 5. Long-term storage: two prepared options, both OFF

Prometheus keeps 15 d (or 16 GB) on the volume; after that data is gone. If you want months or years you have these options.

**Measure first.** Samples per second and series count decide size and cost:
```
rate(prometheus_tsdb_head_samples_appended_total[5m])      # samples/s ingested
prometheus_tsdb_head_series                                 # active series
rate(prometheus_tsdb_compaction_chunk_size_bytes_sum[1h]) / rate(prometheus_tsdb_compaction_chunk_samples_sum[1h])   # bytes per sample on disk (about 1-2)
```
Monthly samples = `rate * 2,592,000`. Azure cost estimate = `monthly_samples / 10,000,000 * <price per 10M samples ingested>` plus query samples; take the price from https://azure.microsoft.com/pricing/details/monitor/ (not quoted here on purpose).

### 5a. Thanos sidecar + Hetzner Object Storage (disabled)
- What is already prepared: the (commented) `thanos:` / `thanosService` blocks in `apps/monitoring/values.yaml` and `apps/monitoring/overlay/thanos-objstore.yaml` (ExternalSecret that renders `objstore.yml`, type S3). Enable by uncommenting both and the file in `overlay/kustomization.yaml`.
- Owner steps: create a bucket in Hetzner Console > Object Storage in **hel1** (same location as the node; other locations: fsn1, nbg1; endpoint `<location>.your-objectstorage.com`), create S3 credentials, put `bucket`, `endpoint` (`hel1.your-objectstorage.com`), `access_key`, `secret_key` into OpenBao `secret/cluster/monitoring/thanos-objstore`. Check the current Hetzner Object Storage price on their pricing page (a base fee includes a storage and traffic quota).
- Not prepared (needs its own bundle): **Store Gateway** (about 256-512 Mi), **Querier** (about 128-256 Mi, Grafana datasource must then point to it instead of Prometheus), **Compactor** (about 256-512 Mi, singleton, needs scratch disk 10 Gi+ for compaction), optionally Query Frontend. The sidecar itself is about 64-128 Mi. Total about 0.7-1.4 GiB on a node that is already overcommitted: **poor value for one node**.
- When it pays off: several Prometheus servers/clusters under one query view, retention of years, or Prometheus on a small disk. Lighter alternatives: **VictoriaMetrics** (single binary, much lower RAM and disk per sample, long retention locally on one volume, PromQL-compatible MetricsQL, drop-in remote_write target) or **Mimir** (horizontally scalable, heavier, built for many tenants). For one node, simply raising Prometheus retention and PVC size (volumes can be expanded online) beats all of them.

### 5b. remote_write to an Azure Monitor workspace (disabled)
Azure Monitor managed service for Prometheus stores the data (18 months retention, storage included; billed per ingested and per queried sample). Facts from Microsoft Learn ([Connect self-managed Prometheus](https://learn.microsoft.com/azure/azure-monitor/metrics/prometheus-remote-write-virtual-machines)): non-Azure clusters authenticate with a Microsoft Entra application (Prometheus >= 2.48; operator field `remoteWrite[].azureAd.oauth{clientId, tenantId, clientSecret{name,key}}`, `cloud: AzurePublic`); the identity needs the role **Monitoring Metrics Publisher** on the workspace's data collection rule (DCR), and the role takes up to about 30 min to apply (403 meanwhile). The old Azure Monitor *sidecar* approach is deprecated (unsupported from 2027-03-31): we use direct remote_write, no sidecar.
- Prepared: commented `remoteWrite:` block in `values.yaml` with `writeRelabelConfigs` that **keeps only an allow-list** (up, node CPU/memory/disk/network, container CPU/memory, kube-state pod/deployment/node status, kubelet volume stats, apiserver request basics, `partdb_*`/`wiki_*` app metrics), and `overlay/azure-monitor.yaml` (ExternalSecret of the client secret from `secret/cluster/monitoring/azure-monitor`, key `client_secret`). The regex is a starting point: extend it deliberately after measuring.
- Owner steps: create an Azure Monitor workspace (Managed Prometheus is enabled with it); Entra app "Prometheus remote write (k3s)" + client secret; on the workspace's DCR: IAM > add role assignment *Monitoring Metrics Publisher* to that app; copy the workspace's *metrics ingestion endpoint* and the DCR immutable id into the URL in `values.yaml`; put `client_secret` into OpenBao; uncomment both. Query it from Grafana with an Azure Monitor/Prometheus datasource (extra setup, not prepared).
- Cost scales with samples: without the allow-list a 4 vCPU node ships tens of thousands of series. Compute with the formula in "Measure first" before enabling.

### Comparison

| | Local only (today) | Thanos + Hetzner Object Storage | Azure Monitor workspace |
|---|---|---|---|
| Retention | 15 d (more with a bigger PVC) | years, as much as the bucket | 18 months |
| Extra RAM on the node | 0 | about 0.7-1.4 GiB (sidecar, store, querier, compactor) | about 0 (remote_write queue, a few tens of MiB) |
| Moving parts | 0 | 4 extra components to operate | 0 in cluster, Azure resources outside |
| Cost | volume only | bucket fee + traffic | per sample ingested + queried; scales with the allow-list |
| Where the data lives | your node | Hetzner (EU) | Azure region of the workspace |
| Query | Grafana datasource Prometheus | Grafana datasource = Thanos Querier | Azure Monitor/Prometheus datasource in Grafana, or Azure Monitor UI |
| Fits | one node, short-term debugging | many clusters, DIY | you already live in Azure and want zero ops |

### Optional Azure extras (not prepared)
- **Log Analytics** as a sink for *security-relevant* logs only (e.g. audit logs, auth failures): Alloy has `loki.write` only for Loki, so this needs an extra exporter (OTLP/Azure Monitor); the first 5 GB per month per billing account is free, 31 days retention free (verify on the pricing page). Keep bulk pod logs in Loki.
- **Azure Arc-enabled Kubernetes** (Container Insights, workload identity federation instead of a client secret): later option; the Arc agents plus the extensions add roughly 0.5-1 GiB RAM and tens of pods on this single node (measure before adopting). Workload identity would remove the client secret in OpenBao (needs Prometheus >= 3.7.0 and a cluster OIDC issuer; k3s needs extra apiserver setup).

## 6. Day-to-day
- Add monitoring for an app: ship a `ServiceMonitor` (selected cluster-wide, no label needed). Alert rule: `PrometheusRule`.
- Dashboards as code: a ConfigMap with label `grafana_dashboard: "1"` in `monitoring` is picked up by the sidecar.
- Retention is two caps (15 d and 16 GB): whichever comes first. Resize the PVC by editing the Prometheus `storageSpec` (hcloud volumes expand online, `allowVolumeExpansion` is true) **and** `retentionSize`.
- Chart upgrades: bump `version` in `fleet.yaml`, read the release notes; CRDs of kube-prometheus-stack are not upgraded by Helm after the first install (apply them by hand on major bumps).

## 7. Open questions for discussion
1. Cloudflare Access (`allow-pcb-team`) in front of grafana.gedicke.dev as for the wiki, or Entra only (as Rancher)? With Entra only, the Grafana login page is public.
2. Role names `GrafanaAdmin|Admin|Editor|Viewer` (Grafana maps these app role values itself; done 2026-12-02: GrafanaAdmin -> k3s-admins, Viewer -> pcb-team) and which groups get which; should `pcb-team` see logs at all, or only metrics (Viewer sees Loki too; separate datasource permissions need Grafana Enterprise/RBAC)?
3. Long-term metrics: stay local, Thanos on Hetzner, Azure Monitor, or VictoriaMetrics? Only after one week of real sample-rate numbers.
4. Alert receivers (mail, Teams webhook, ntfy) and which alerts matter on one node (disk, memory, pod crashloop, certificate/tunnel down).
5. Log scope: all namespaces (default) or exclude noisy/sensitive ones (logseq desktop, openbao audit)? Loki has no per-stream access control.
6. 10 Gi Loki volume: is 14 d enough or too much? Measure `sum(rate({cluster="k3s"}[1h]))` bytes per day first.
7. Own monitoring of the monitoring: a dead-man's-switch alert (Watchdog is built in) to an external receiver.
8. Disabled k3s control-plane monitors: accept, or reconfigure k3s on the next cluster change?
9. (Resolved: metrics-server is the hetzner-k3s addon, no bundle.)
10. Grafana MCP: Viewer service account sees every datasource and dashboard. Accept, or restrict with `--loki-enforced-matchers`/namespaces?
