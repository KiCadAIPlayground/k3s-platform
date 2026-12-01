# Cloudflare Access (OpenTofu)

Cloudflare Access (zero trust, Entra as identity provider) decides who may open a hostname. It is managed as code in `infra/cloudflare/main.tf` and run by the owner. DNS and tunnel routes are **not** there: the tunnel controller creates them from each Ingress ([dns](dns.md)).

- **What is in `main.tf`:** a map `hostname => { name, group }`. Each entry becomes an Access application and an allow policy for one Entra group (`pcb-team` or `k3s-admins`). Today: kicad, docs, solidcraft, architecture, landscape, site, zensical (`pcb-team`); logseq, notes, code, openbao (`k3s-admins`).
- **No Access app on purpose:** `mcp` (the gateway authenticates itself), `kroki` (stateless renderer), and apps with their own login (Homarr, Grafana, NetBox, Rancher, Part-DB).
- **Rule:** an Ingress may lose `disable-dns-management` only once its hostname has an Access app here, or the app has its own login.
- **State:** local `terraform.tfstate` in `infra/cloudflare` (gitignored, no secrets). Move to a remote backend once a second person runs tofu.

## Add a hostname
1. Add the Ingress in the app bundle ([dns](dns.md)).
2. Add one line to the map in `main.tf` with the right group.
3. Owner runs, with the OpenTofu token from OpenBao in `CLOUDFLARE_API_TOKEN` (never in chat):
   ```sh
   tofu -chdir=infra/cloudflare init && tofu -chdir=infra/cloudflare plan
   tofu -chdir=infra/cloudflare apply
   ```
4. Check: opening the hostname in a private window shows the Entra login.

Token creation and rotation: [tokens](tokens.md).
