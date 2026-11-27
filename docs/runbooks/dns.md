# DNS from YAML (Cloudflare tunnel ingress controller)

Hostnames live in each app's `Ingress` (`ingressClassName: cloudflare-tunnel`). The controller (bundle [apps/tunnel-controller](../../apps/tunnel-controller/fleet.yaml)) turns every such Ingress into a tunnel route and a proxied CNAME `<host> -> <tunnel-id>.cfargotunnel.com`, and runs the connector pods. There is no `cloudflared` config file any more and no `cloudflared tunnel route dns`. Cloudflare Access applications are keyed by hostname, so they keep working.

## Choice and maintenance verdict
`STRRL/cloudflare-tunnel-ingress-controller`, chart and app `0.1.0` (release 2026-08-12, tag `v0.1.0`; connector image `ghcr.io/strrl/cloudflared:2026.7.3-host-metrics.1`). Checked 2026-11-27: not archived, last push 2026-11-22, 19 open issues, a release every few weeks, an e2e suite, MIT. Maintained, so no alternative needed (the next closest would be `adyanth/cloudflare-operator`, CRD based).

## Pieces
| What | Where |
|---|---|
| Controller, class `cloudflare-tunnel`, namespace `cloudflare-tunnel` | `apps/tunnel-controller` |
| Credentials: Secret `cloudflare-tunnel` (keys `api_token`, `account_id`, `tunnel_name`) | ExternalSecret from OpenBao `secret/cluster/cloudflare/tunnel-controller` (`api_token`, `account_id`); tunnel name `k3s-platform` is a literal in the ExternalSecret |
| Token | `scripts/tokens/cloudflare.sh tunnel-controller [--apply --bao]`: Account Cloudflare Tunnel Edit plus zone `gedicke.dev` DNS Edit and Zone Read, expiring (90 days default) |
| Hostnames | `Ingress` objects: partdb, docs (Wiki.js), home (Homarr), mcp (gateway), netbox, grafana, logseq, notes, rancher (all `*.gedicke.dev`) |

The controller creates the **new** tunnel `k3s-platform` itself if it does not exist (`tunnel_name`). The old tunnel `k3s` keeps serving the old cluster untouched.

Per-Ingress annotations (prefix `cloudflare-tunnel-ingress-controller.strrl.dev/`): `backend-protocol`, `http-host-header`, `disable-dns-management: "true"` (keep the route but leave the DNS record alone), and the origin-request tuning ones. Events on a bad Ingress: `kubectl describe ingress`.

## Does the controller overwrite foreign DNS records?
Read from the source (`pkg/cloudflare-controller/dns.go`, 2026-11-27):
- For each hostname it manages a CNAME and an ownership TXT record `_ctic_managed.<host>`.
- If a CNAME for the hostname already exists **without** the ownership TXT, it logs `WARNING: overriding DNS record not managed by this controller` and **updates the existing CNAME in place** to the new tunnel. So the old `k3s` tunnel CNAME is simply repointed; no delete step is needed and there is no gap beyond Cloudflare's own propagation (proxied records, seconds). This is why the repo uses the `disable-dns-management` annotation as the cutover switch (next section).
- With `disable-dns-management: "true"` it creates and updates nothing for that host; it only removes records it owns itself (TXT present for its tunnel).
- It only reads CNAME and TXT records. An A/AAAA or other record type on the same name is not touched and would conflict at Cloudflare, so check there is none.
- It deletes a CNAME only when the matching ownership TXT for this tunnel exists. So records of the old tunnel are never deleted by it, and it never deletes records it took over until the Ingress is removed.
- Verify on the first hostname before moving the rest; `kubectl -n cloudflare-tunnel logs deploy/tunnel-controller-cloudflare-tunnel-ingress-controller` shows the warning and the update.

## Cutover per hostname (OLD cluster to NEW cluster)
Because the controller **repoints a foreign CNAME as soon as an Ingress with that host exists**, every Ingress in this repo ships with the annotation `cloudflare-tunnel-ingress-controller.strrl.dev/disable-dns-management: "true"` (and a `CUTOVER` comment). While it is set, the route exists on the new tunnel but no DNS record is created or changed: the hostname keeps serving from the old cluster. Moving a hostname is a PR that deletes that annotation. (Without it, bringing up the whole GitRepo would move every hostname at once, to apps that are not ready yet.)

Per app, after it is healthy on the new cluster (check with `kubectl port-forward`) and its data is in place:
1. Pre-check: `dig +short <host> CNAME` shows the old tunnel id (`bbf7e996-...cfargotunnel.com`). Note any Cloudflare Access app on the host (keyed by hostname, stays).
2. **OWNER OK**, then PR: remove the annotation (and the CUTOVER comment) from that app's Ingress, merge. Fleet applies; the controller updates the existing CNAME in place to `<new-tunnel-id>.cfargotunnel.com` and writes the ownership TXT within seconds.
3. Check: `dig +short <host> CNAME` shows the new tunnel; `curl -sI https://<host>` returns the new app; Access/SSO login works. The controller log shows the `overriding DNS record not managed by this controller` warning for the first one.
4. Rollback (needs care, the controller keeps reconciling): PR that sets the annotation again **and** immediately repoint the CNAME in the Cloudflare dashboard to the old tunnel. With the annotation set the controller only drops its ownership TXT if the CNAME no longer points at its tunnel; if it still points at the new tunnel when it reconciles, it deletes that CNAME and the host is down until you recreate it. Do not just delete the Ingress (it deletes the CNAME it owns). Check with `dig` afterwards. Cheaper: test with port-forward first so rollback is rare.
5. The old cluster's `cloudflared` config still lists the hostname; harmless, it simply stops receiving traffic. Retiring the old tunnel is the last step of the migration (not part of this repo).
Suggested order: `docs`, `home`, `grafana`, `netbox`, `logseq`, `notes`, `partdb`, `rancher`, `mcp` last (it is the one clients depend on). `rancher` is a manual Helm release: change the values and `helm upgrade`.
After the last hostname has moved, the annotation exists nowhere and new apps follow the plain rule: Ingress with class `cloudflare-tunnel` and a hostname, nothing else.

## First setup (owner actions)
1. Create the scoped token: `scripts/tokens/cloudflare.sh tunnel-controller` (dry-run), then `--apply --bao` after OK (needs `CF_ACCOUNT_ID`, `CF_ZONE_ID`, the bootstrap token in a mode 600 file; value goes to OpenBao via stdin, never printed).
2. Write the account id (not secret): `bao kv patch -mount=secret cluster/cloudflare/tunnel-controller account_id=<id>`.
3. Merge; the bundle deploys; `kubectl -n cloudflare-tunnel get pods` shows the controller and `controlled-cloudflared-connector`.
4. Test with a throwaway hostname first (`test.gedicke.dev` on the test cluster).
