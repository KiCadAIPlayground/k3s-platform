# SolidCraft

Parametric 3D CAD ([tangency-labs/solidcraft](https://github.com/tangency-labs/solidcraft), Rust compiled to WASM) in the
browser at https://solidcraft.gedicke.dev. Bundle `apps/solidcraft`.

- **What runs:** the upstream image `ghcr.io/tangency-labs/solidcraft-web` (static site, unprivileged nginx on 8080).
  The CAD runs entirely in the browser. The pod only serves files, so it has no volume, no secrets and no egress.
- **Where designs live:** in each user's browser storage (OPFS). Nothing is stored on the server, and clearing site data
  deletes the designs. Use File > Save to download `.sc` files and put them in git next to the KiCad project.
- **Access:** Cloudflare Access app (pcb-team) from `infra/cloudflare`. Saving needs HTTPS, which the tunnel provides.
- **Update:** bump the tag and digest in `apps/solidcraft/solidcraft.yaml`
  (`docker buildx imagetools inspect ghcr.io/tangency-labs/solidcraft-web:<version>`, use the index digest).
- **Not set up (yet):** the MCP server (`solidcraft-cli mcp --http`, headless). It keeps one shared session in RAM for
  every client, so it needs a decision on per-user sessions before it goes into the gateway.
