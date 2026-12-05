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
- The OAuth server key pair is generated and lives in `uploads/oauth_{private,public}.key` on the persistent PVC (per-user SSO MCP works with it). It is not in OpenBao, so back it up. If the files are missing, generate them as `www-data`: `php bin/console partdb:oauth:generate-keys`.
- Users need the permission "Use MCP tools" (API group). It's set on the groups admins and users.
- Connect: `claude mcp add --transport http partdb https://partdb.gedicke.dev/mcp`, then `/mcp` → Authenticate. That goes Part-DB login → SSO → Entra → consent screen (choose the scope: read-only or edit).
- Bootstrap after a fresh install: `scripts/partdb/bootstrap.sh` (users mcp-bot + kicad, MCP permission on groups admins/users, tokens into OpenBao).
- Also behind the gateway (D-22 revised, owner 2026-11-24): target `partdb`, shared identity Part-DB user `mcp-bot` with an API token of scope `edit` (OpenBao `secret/cluster/mcp/partdb`, see [mcp-gateway](mcp-gateway.md)). Writes via the gateway show up as `mcp-bot`. Per-person access stays possible directly at `https://partdb.gedicke.dev/mcp` (above). Part-DB group permissions for `mcp-bot` still to be reviewed.

## Info providers: LCSC and Octopart
- **LCSC**: `PROVIDER_LCSC_ENABLED=1` and `PROVIDER_LCSC_CURRENCY=EUR` in `values.yaml` (no API key). In the UI use "Create from info provider" with an LCSC number (`Cxxxxx`) to get datasheet, parameters and prices. The MCP tools `search_info_providers` and `create_part_from_info_provider` use the same provider. Because the values come from env vars, the provider setting is locked in the UI: change it in `values.yaml`.
- **Octopart** (Nexar API): the owner configured the key in the Part-DB settings (UI, stored in the DB, not in git or OpenBao). The Nexar quota is limited, so use LCSC first and Octopart as the fallback (the `pcb-design` skill does the same, see [kicad](kicad.md)).
- **Browser plugin**: `BROWSER_PLUGIN_ENABLED=1` in `values.yaml` (off by default, the endpoint answers 451). It lets a supplier page in the browser create a part.

## KiCad integration
Part-DB is the KiCad HTTP library `Part-DB` for the browser KiCad ([kicad](kicad.md)). Overlay files: [statefulset-kicad.yaml](../../apps/partdb/overlay/statefulset-kicad.yaml), [kicad-team-lists.yaml](../../apps/partdb/overlay/kicad-team-lists.yaml).
- **Autocomplete lists** for the KiCad symbol and footprint fields: an init container `kicad-lists` (same image as the app) writes `symbols_custom.txt` and `footprints_custom.txt` into `public/kicad`: the image's official lists plus our team library from the ConfigMap `partdb-kicad-team-lists`. After the team library gains symbols or footprints, update the ConfigMap. Part-DB only uses the custom lists when System settings > Misc > KiCad EDA > "Use custom list" is on: **that toggle is manual (UI, stored in the DB)**, not set by git.
- **Footprint preview images** (repo `Part-DB/kicad-footprint-images`) live on the data PVC (subPath `custom_footprints`, mounted at `public/custom/footprints`), so they survive restarts. Download them once: `kubectl -n partdb exec partdb-0 -c part-db -- su www-data -s /bin/sh -c 'php bin/console partdb:attachments:download-footprint-images'`.
- **Footprints in Part-DB mirror the KiCad footprints** (the library as a tree), each with a preview image and the STEP 3D model.
- Parts made for a board get lib_id `Part-DB:<part>`; the board repos also have a Part-DB project per board (see [kicad](kicad.md)).

## Console commands
Always run them as `www-data`. Run as root, they stop at a prompt and can leave root-owned files in `var/cache`:
`kubectl -n partdb exec partdb-0 -c part-db -- su www-data -s /bin/sh -c 'php bin/console <cmd>'`

## Backup
SQLite: `kubectl -n partdb exec partdb-0 -c part-db -- cat /var/www/html/var/db/app.db > ~/Backups/partdb/app-$(date +%Y%m%d-%H%M).db` (chmod 600). The first one was taken 2026-11-24, before SAML.

### Move to platform-db (PostgreSQL), done 2026-12-03

Part-DB runs on `partdb` on platform-db. The old SQLite file `var/db/app.db` stays on the volume as a read-only fallback
(and in ~/Backups/partdb). How it was done, for reference:
1. Backup as above, then `php bin/console partdb:maintenance-mode --enable "Moving to PostgreSQL"` (as www-data).
2. In the pod: `DATABASE_URL=<postgres url> php bin/console partdb:migrations:convert-db-platform "sqlite:///%kernel.project_dir%/var/db/app.db"`
   (the converter copies everything from the given source URL into the configured database).
3. PR: `DATABASE_URL` in `values.yaml` extraVars to `postgresql://partdb:$(DB_PASSWORD)@platform-db-rw.platform-db.svc.cluster.local:5432/partdb?serverVersion=18&charset=utf8`,
   with `DB_PASSWORD` from Secret `partdb-db` listed before it. Keep `app.db` on the volume as the fallback.
4. Compare row counts of every table. On 2026-12-03 the converter silently skipped 4 standalone parts (ids 39, 46, 73, 175;
   no dependents); they were copied with plain SQL INSERTs. Then `partdb:maintenance-mode --disable`.

Backups now follow platform-db (CNPG), not the SQLite command above.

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

## AI info providers (Claude)
Part-DB 2.21 can create parts with an LLM: **AI web extractor** (part data from any shop URL) and **Create part from
file** (from a datasheet PDF/image). Platform "Generic (OpenAI compatible)" = Anthropic's OpenAI-compatible API:
`AI_GENERIC_BASE_URL=https://api.anthropic.com` and `AI_GENERIC_API_KEY` (Secret `partdb-ai` <- OpenBao
`cluster/llm/anthropic`, the Anthropic Console key) in `values.yaml`; env wins over the settings UI. Platform and model
are chosen in Part-DB: Settings > Info providers > AI web extractor / AI file extractor (platform "Generic", model e.g.
`claude-haiku-5-5` for cheap runs, `claude-sonnet-5-5` for hard datasheets). Calls only happen when someone uses these
two functions; each costs API tokens on the Anthropic account. Later: route through the LLM gateway with its own key.
