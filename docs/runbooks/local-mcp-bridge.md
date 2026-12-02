# Local MCP bridge (MCP servers on the owner's Mac)

The MCP gateway (`apps/mcp-gateway`) can reach MCP servers that run on the owner's Mac, over Tailscale. Nothing is exposed to the internet: the only way in is the gateway's Entra login, and only for `mcp.admin`.

First target: **`local-solidcraft`**, the SolidCraft desktop MCP (`/Applications/SolidCraft.app/Contents/MacOS/solidcraft-cli mcp`, stdio).

```
client -> mcp.gedicke.dev (Entra, mcp.admin) -> agentgateway (ns mcp)
  -> Service mcp/mac-mcp (ExternalName, set by the Tailscale operator)
  -> egress proxy pod in ns tailscale (tag:k8s-mcp-egress) -> tailnet
  -> Mac 100.x:8811 supergateway (API key) -> solidcraft-cli mcp (stdio)
```

| Piece | Where |
|---|---|
| Tailscale operator 1.104.7 (Helm, images pinned by digest), OAuth Secret `operator-oauth` from OpenBao | `apps/tailscale-operator/` -> ns `tailscale` |
| NetworkPolicy: egress proxies for ns `mcp` accept traffic only from the gateway pod | `apps/tailscale-operator/overlay/networkpolicy.yaml` |
| Egress Service `mac-mcp` (annotation `tailscale.com/tailnet-fqdn`, **the Mac's name is set only here**), one port per local MCP | `apps/mcp-gateway/local-mcp.yaml` |
| Gateway target `local-solidcraft` -> `mac-mcp.mcp.svc.cluster.local:8811/mcp`, condition `mcp.admin` | `apps/mcp-gateway/gateway.yaml` |
| API key the gateway sends (`Authorization: Bearer`), Secret `local-solidcraft-mcp-token` | `apps/mcp-gateway/secrets.yaml`, OpenBao `secret/cluster/mcp/local-solidcraft` |
| Mac: launchd agent with supergateway, bound to the Mac's Tailscale IP only | [`scripts/local-mcp-bridge/`](../../scripts/local-mcp-bridge/README.md) |

Offline is normal: when the Mac sleeps or the agent is stopped, the target has no tools and the rest of the gateway keeps working (`failureMode: FailOpen`, same as an unseeded `wiki`). The same holds before the operator or the secret exist.

## Owner actions, in order
1. **Tailscale ACL** (admin console > Access controls). Merge into the existing policy, keep what is there (`tag:k3s` etc.):
   ```json
   {
     "tagOwners": {
       "tag:k8s-operator": ["autogroup:admin"],
       "tag:k8s": ["tag:k8s-operator"],
       "tag:k8s-mcp-egress": ["tag:k8s-operator"]
     },
     "hosts": {
       "owner-mac": "100.89.62.9"
     },
     "grants": [
       {"src": ["tag:k8s-mcp-egress"], "dst": ["owner-mac"], "ip": ["tcp:8811"]}
     ]
   }
   ```
   `owner-mac` is the Mac's Tailscale IP (`tailscale ip -4`; stable per device). **Only this grant may reach port 8811**: if the policy still has the default allow-all rule (`"src": ["*"], "dst": ["*"]` in `grants` or `acls`), every tailnet device (also the k3s nodes, `tag:k3s`) can reach the port; then narrow that rule first. The API key still protects the port, but the ACL is the intended boundary. Another local MCP adds its port to `ip` (`"tcp:8811", "tcp:8812"`).
2. **OAuth client** for the operator (admin console > Settings > OAuth clients, called "trust credentials" in newer consoles): scopes **Devices > Core: Write**, **Keys > Auth Keys: Write**, **General > Services: Write** (each with Read), tag **`tag:k8s-operator`**. Paste `client_id` and `client_secret` into OpenBao `secret/cluster/tailscale/operator` in the UI (Claude may pre-create the path with `REPLACE_ME` values). Never in chat.
3. **Merge the PR**, then the main session adds `apps/tailscale-operator` to `fleet/gitrepo.yaml` (and re-applies the GitRepo once, see [fleet](fleet.md)). Check: `kubectl -n tailscale get pods` (operator Running), a device `tailscale-operator` (tag:k8s-operator) in the admin console, then `kubectl -n tailscale get pods` shows `ts-mac-mcp-*` and a device `mcp-mac-mcp` (tag:k8s-mcp-egress). `kubectl -n mcp get svc mac-mcp` shows `externalName` rewritten to `ts-mac-mcp-*.tailscale.svc.cluster.local`.
4. **Mac**: `scripts/local-mcp-bridge/install.sh` (dry run, read it), then `--apply`. It creates `~/.config/local-mcp-bridge/solidcraft.key` (600) and loads the launchd agent. If macOS asks whether `node` may accept incoming connections, allow it.
5. **Key into OpenBao**: `pbcopy < ~/.config/local-mcp-bridge/solidcraft.key`, paste as `token` at `secret/cluster/mcp/local-solidcraft` in the UI, then clear the clipboard. The ESO policy `eso-mcp` already allows `cluster/mcp/local-*` (re-apply policies with `scripts/bao-apply-policies.sh` if that role is in use).
6. **Test** (below).

## Test
On the Mac (the server itself; expect `401` without the key, a JSON-RPC `result` with it):
```sh
ip=$(tailscale ip -4)
curl -s -o /dev/null -w '%{http_code}\n' -X POST "http://$ip:8811/mcp" -H 'Content-Type: application/json' -d '{}'   # 401
printf 'header = "Authorization: Bearer %s"\n' "$(cat ~/.config/local-mcp-bridge/solidcraft.key)" |
  curl -sS -K - -X POST "http://$ip:8811/mcp" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | head -c 400; echo
tail -n 20 ~/Library/Logs/local-mcp-bridge-solidcraft.log
```
From the cluster, the way the gateway reaches it (an ephemeral curl container inside the gateway pod, so the NetworkPolicy admits it). A `401` proves cluster -> egress proxy -> tailnet -> Mac works; the key is not needed for that:
```sh
export KUBECONFIG=$PWD/cluster/kubeconfig
pod=$(kubectl -n mcp get pod -l app.kubernetes.io/name=mcp-gateway -o name | head -n1)
kubectl -n mcp debug "$pod" -i --image=curlimages/curl:8.23.0 -- \
  curl -s -o /dev/null -w '%{http_code}\n' -X POST http://mac-mcp.mcp.svc.cluster.local:8811/mcp -H 'Content-Type: application/json' -d '{}'
# 401 = OK; timeout = ACL, proxy or Mac agent; DNS error = operator has not rewritten mac-mcp yet
```
End to end: Claude Code connected to `https://mcp.gedicke.dev/team/mcp` as a `k3s-admins` member, `/mcp` lists tools prefixed `local-solidcraft_`. As a `pcb-team` member they must not appear. Sleep the Mac: the other targets keep working.

## Add another local MCP
1. Mac: `scripts/local-mcp-bridge/install.sh --name <name> --port 8812 --cmd "<stdio command>"`, then `--apply` (own agent, own key file).
2. `apps/mcp-gateway/local-mcp.yaml`: add `{name: <name>, port: 8812, protocol: TCP}` to `mac-mcp`.
3. `apps/mcp-gateway/gateway.yaml`: copy the `local-solidcraft` target as `local-<name>` with `port: 8812` and Secret `local-<name>-mcp-token`; `apps/mcp-gateway/secrets.yaml`: copy its ExternalSecret with key `cluster/mcp/local-<name>`.
4. Tailscale ACL: add `"tcp:8812"` to the grant. OpenBao: paste the new key file at `secret/cluster/mcp/local-<name>`.
5. PR, merge, test as above with the new port.

A second Mac: a second Service (own `tailnet-fqdn`), its own `hosts` entry and grant.

## Security notes
- **The bridged MCP acts with the Mac user's rights.** Whatever its tools do (read or write files, run the app) happens as the owner on the owner's Mac. That is why the target is `mcp.admin` only: never add `mcp.access` or a team role to a `local-*` target.
- Three layers, each sufficient alone against a different attacker: the gateway (Entra login + `mcp.admin`), the tailnet ACL (only `tag:k8s-mcp-egress` reaches the port) plus the NetworkPolicy (only the gateway pod reaches the egress proxy), and the supergateway API key. The key matters because macOS accepts packets for its Tailscale IP that arrive on another interface (weak host model), so a device on the same LAN could otherwise reach the port.
- supergateway binds only to the Tailscale IP (`--host`, the script refuses anything outside 100.64.0.0/10). The connection proxy -> Mac is plain HTTP inside WireGuard.
- Writes are attributed to nobody but the owner: there is no per-caller identity behind the gateway.
- Switch off: `scripts/local-mcp-bridge/install.sh --uninstall` (Mac), or remove the grant in the ACL. Rotate the key: delete the key file, `--apply` again, paste the new value into OpenBao. ESO syncs it within an hour and the agentgateway controller picks up the Secret without a restart; upstream sessions already open keep the old key until they end.
- `supergateway@4.3.0` is pinned; `npx` fetches it from npm on first start (cached afterwards). Same supply-chain trade-off as `apps/mcp-gateway/bitwarden.yaml`.
