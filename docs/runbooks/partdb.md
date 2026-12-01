# Part-DB

Chart `part-db/part-db` 0.1.2 (repo https://part-db.github.io/helm-charts), image `jbtronics/part-db1:v2.21.3` (pinned by digest in `image.tag`), namespace `partdb`, release `partdb`. Values: [apps/partdb/values.yaml](../../apps/partdb/values.yaml); Fleet bundle definition: [apps/partdb/fleet.yaml](../../apps/partdb/fleet.yaml). Fleet deploys it from `main` (no `takeOwnership`: nothing was installed by hand); the manual helm commands below are for debugging.

Key values: `fullnameOverride: partdb` (Service `partdb.partdb.svc:80`), `TRUSTED_PROXIES` 10.0.0.0/8, SQLite on 10 Gi PVC `data-partdb-0` (`hcloud-retain`). Hostname `partdb.gedicke.dev` comes from the chart's Ingress (`ingress.enabled`, class `cloudflare-tunnel`, [dns](dns.md)). On `k3s-platform` it starts with an empty database: the first admin password is printed by the init container (below), then SAML roles apply.

## Secrets

Secret `partdb-app-secret` is created by External Secrets from OpenBao, and `extraVars` reads it. Never commit the values or recreate the Secret by hand.

| Key | OpenBao path | Note |
|---|---|---|
| `APP_SECRET` | `secret/cluster/partdb/app` | Symfony secret |
| `SAML_SP_PRIVATE_KEY`, `SAML_SP_X509_CERT` | `secret/cluster/partdb/saml` | Part-DB's own SAML key pair, self-signed, valid 10 years (to 2036-11) |
| `OAUTH2_ENCRYPTION_KEY` | `secret/cluster/partdb/oauth` | Never change it: that invalidates every refresh token. Generate it as `www-data`: `su www-data -s /bin/sh -c 'php bin/console partdb:oauth:generate-secret --no-interaction'` |

## Login: Entra SSO (SAML)
- Entra enterprise app **"Part-DB (k3s)"** (appId in `~/.config/entra-partdb-appid`), created via Graph from the non-gallery template.
  - Entity ID `https://partdb.gedicke.dev/sp`, ACS `https://partdb.gedicke.dev/saml/acs`, logout `https://partdb.gedicke.dev/logout`.
  - IdP values (entity ID, SSO URL, signing cert) are in `values.yaml`. They are public, not secrets.
  - The signing cert expires 2029-11-24. Renew it with `addTokenSigningCertificate`, set `preferredTokenSigningKeyThumbprint` and update `SAML_IDP_X509_CERT`.
- Claims come from the claims mapping policy "Part-DB SAML claims", so they can't be edited in the portal:
  - NameID = UPN, which becomes the Part-DB username;
  - `email` = mail, `firstName` = givenname, `lastName` = surname;
  - `group` = assigned app roles.
- App roles (assignment required), mapped by `SAML_ROLE_MAPPING`:

| App role | Assigned to | Part-DB group |
|---|---|---|
| `partdb.admin` | `k3s-admins`, and Philip's group `grp-app-partdb-admin` (placeholder name, see [identity](identity.md)) | 1 admins |
| `partdb.editor` | `pcb-team` | 3 users |
| (other) | - | 2 readonly |

- The group is re-applied on every login. Change a person's rights in Entra (group membership), not in Part-DB.
- Break-glass: the local user `admin` keeps its password login. SAML users have no password.
- **`requestedAuthnContext: false`** (PR #15): Part-DB's SAML config is mounted from [apps/partdb/overlay](../../apps/partdb/overlay/saml-config.yaml) (kustomize post-render) with `requestedAuthnContext: false`. Without it Entra refuses passkey/MFA sign-ins with `AADSTS75011`. **Re-copy the upstream SAML config file into the overlay on every Part-DB upgrade** and re-apply the setting.
- `TRUSTED_HOSTS` is deliberately unset for now (owner decision).

## MCP (AI agents): direct per person, and via the gateway
- `OAUTH_SERVER_ENABLED=1` and `OAUTH_DCR_ENABLED=1` (Claude Code registers itself); `MCP_ENABLED=1` and `MCP_EDITING_ENABLED=1` (writes allowed, owner decision 2026-11-24).
- The OAuth signing keys are in `uploads/oauth_{private,public}.key` on the PVC. If they're missing, generate them as `www-data`: `php bin/console partdb:oauth:generate-keys`.
- Users need the permission "Use MCP tools" (API group). It's set on the groups admins and users.
- Connect: `claude mcp add --transport http partdb https://partdb.gedicke.dev/mcp`, then `/mcp` → Authenticate. That goes Part-DB login → SSO → Entra → consent screen (choose the scope: read-only or edit).
- Bootstrap after a fresh install: `scripts/partdb/bootstrap.sh` (users mcp-bot + kicad, MCP permission on groups admins/users, tokens into OpenBao).
- Also behind the gateway (D-22 revised, owner 2026-11-24): target `partdb`, shared identity Part-DB user `mcp-bot` with an API token of scope `edit` (OpenBao `secret/cluster/mcp/partdb`, see [mcp-gateway](mcp-gateway.md)). Writes via the gateway show up as `mcp-bot`. Per-person access stays possible directly at `https://partdb.gedicke.dev/mcp` (above). Part-DB group permissions for `mcp-bot` still to be reviewed.

## Info provider: LCSC
`PROVIDER_LCSC_ENABLED=1` and `PROVIDER_LCSC_CURRENCY=EUR` in `values.yaml` (no API key). In the UI use "Create from info provider" with an LCSC number (`Cxxxxx`) to get datasheet, parameters and prices. The MCP tools `search_info_providers` and `create_part_from_info_provider` use the same provider. Because the values come from env vars, the provider setting is locked in the UI: change it in `values.yaml`.

## Console commands
Always run them as `www-data`. Run as root, they stop at a prompt and can leave root-owned files in `var/cache`:
`kubectl -n partdb exec partdb-0 -c part-db -- su www-data -s /bin/sh -c 'php bin/console <cmd>'`

## Backup
SQLite: `kubectl -n partdb exec partdb-0 -c part-db -- cat /var/www/html/var/db/app.db > ~/Backups/partdb/app-$(date +%Y%m%d-%H%M).db` (chmod 600). The first one was taken 2026-11-24, before SAML.

## Install or upgrade

```sh
export KUBECONFIG=$PWD/cluster/kubeconfig
helm repo add part-db https://part-db.github.io/helm-charts
helm upgrade --install partdb part-db/part-db -n partdb --version 0.1.2 -f apps/partdb/values.yaml
```

To upgrade: bump the chart version and/or image tag in values (latest stable, N-05), merge to `main` (Fleet deploys), or rerun the helm command. Back up the volume first; the DB is SQLite.

## First admin

User `admin`. The initial password is printed by the migrate initContainer:

```sh
kubectl -n partdb get pod partdb-0 -o jsonpath='{.status.initContainerStatuses[0].state.terminated.message}'
```

Change it on first login. The `anonymous` user is in no group with write rights: public read only (Q3).
