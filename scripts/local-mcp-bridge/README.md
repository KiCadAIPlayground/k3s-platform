# local-mcp-bridge (Mac side)

Serves a stdio MCP server on this Mac to the k3s MCP gateway over Tailscale. Whole picture, owner steps, ACL and tests: [docs/runbooks/local-mcp-bridge.md](../../docs/runbooks/local-mcp-bridge.md).

`install.sh` writes a launchd agent `dev.gedicke.local-mcp-bridge.<name>` that runs

```
npx -y supergateway@4.3.0 --stdio "<cmd>" --outputTransport streamableHttp \
  --host <tailscale ip -4> --port <port> --streamableHttpPath /mcp --apiKeyFile ~/.config/local-mcp-bridge/<name>.key
```

- Listens only on the Mac's Tailscale IPv4 (never `0.0.0.0`), requires the API key (`Authorization: Bearer`).
- Dry run by default: prints the plist (checked with `plutil -lint`) and the `launchctl` calls. `--apply` creates the key (mode 600) if missing, writes the plist, `launchctl bootstrap`. `--uninstall` unloads and removes the plist, the key stays.
- Logs: `~/Library/Logs/local-mcp-bridge-<name>.log`. Status: `launchctl print gui/$(id -u)/dev.gedicke.local-mcp-bridge.<name>`.
- Needs Node (`npx`, Homebrew) and the Tailscale app running. After a reboot launchd retries every 30 s until the Tailscale IP is up.

```sh
scripts/local-mcp-bridge/install.sh                 # SolidCraft, port 8811 (dry run)
scripts/local-mcp-bridge/install.sh --apply
scripts/local-mcp-bridge/install.sh --name foo --port 8812 --cmd "/path/to/foo-mcp"   # another local MCP, then the cluster side (runbook)
scripts/local-mcp-bridge/install.sh --uninstall
```

SolidCraft variant: `--cmd "/Applications/SolidCraft.app/Contents/MacOS/solidcraft-cli mcp --connect 127.0.0.1:7878"` drives the running app (what `solidcraft-cli mcp setup --live` configures) instead of a headless session.
