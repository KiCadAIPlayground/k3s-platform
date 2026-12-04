# InvenTree

Inventory and PLM at https://inventree.gedicke.dev, next to Part-DB. Bundle `apps/inventree`: official chart
`inventree/helm-charts` 0.4.43 (InvenTree 1.7.5), behind Cloudflare Access (pcb-team) because it has no SSO yet.

- **Database:** `inventree` on the shared `platform-db` (role and database in `apps/platform-db/platform-db-apps.yaml`).
  The password is generated in-cluster and copied into Secret `inventree-db` through the ClusterSecretStore `platform-db`.
- **Pods:** server (gunicorn :8000 plus an nginx proxy on :80 serving static and media files) and worker (background tasks).
  Both share the RWO volume `inventree-data` (5 Gi, hcloud-retain), so both run on the burst node, the worker next to the
  server (pod affinity), with the fixed SELinux level `s0:c418,c693`. The init container runs `invoke migrate` and
  `invoke static` on every start.
- **No Redis cache:** fine for a small team; add one (`global.cacheSecrets`) if pages get slow.
- **Upload size:** Cloudflare caps request bodies at 100 MB.

## First login

The first start creates the superuser `admin` from Secret `inventree-admin` (generated once). The owner reads the password:

```bash
kubectl -n inventree get secret inventree-admin -o jsonpath='{.data.INVENTREE_ADMIN_PASSWORD}' | base64 -d | pbcopy
```

Log in, change the password, create personal accounts. The Secret only seeds; changing the password later in the UI is fine.

## Entra SSO

"Sign in with Microsoft" via django-allauth's `microsoft` provider. Entra app **InvenTree (k3s)** (client id
`37d7cc6d-0b1a-41f4-8a98-af2eab33ee63`), assignment required: k3s-admins (role inventree.admin) and pcb-team
(inventree.user). OpenBao `secret/cluster/inventree/oidc` (client_id, client_secret, tenant_id) -> ExternalSecret
`inventree-sso` -> `INVENTREE_SOCIAL_PROVIDERS`. Global settings in `values.yaml` (`INVENTREE_GLOBAL_SETTINGS`, locked in the UI):
SSO login and SSO sign-up on, local sign-up off, new users join group `team`.

- Create group `team` once (Admin center > Groups) with the rights the team should have. Without it, new SSO users have none.
- Entra roles are not mapped: allauth's Microsoft provider only reads Graph `/me`, so InvenTree group sync has no roles to
  read. Make admins by hand (user > superuser/staff).
- Rotate the secret: `scripts/entra-app.sh --name "InvenTree (k3s)" ... --secret-file <file> --rotate`, paste into OpenBao.

## Not done yet

- Cloudflare Access (pcb-team) still in front; it can go once SSO is proven.

- **API from outside** (KiCad InvenTree plugin, scripts): Cloudflare Access blocks it; needs an Access service token or SSO.
- **Backups:** the database follows platform-db (off until the CNPG S3 bucket exists); media files live only on the volume.

## Upgrade

Bump `version` in `fleet.yaml` and the image tag plus digest in `values.yaml` together (chart `appVersion` = image tag).
Read the InvenTree release notes first: migrations run automatically at start and are not reversible.

## Plugins (MCP, KiCad)
Baked into our image `ghcr.io/kicadaiplayground/inventree` (`apps/inventree/image/Dockerfile`, built by `images.yml`):
`inventree-mcp` and `inventree-kicad-plugin`. Not via `plugins.txt` + "check plugins on startup": the chart's init
container runs `invoke migrate` without plugins, and its `remove_stale_contenttypes` would drop the plugins' types; also
no PyPI download at every start. Both are mandatory (`INVENTREE_PLUGINS_MANDATORY`), URL and app integration are on via
`INVENTREE_GLOBAL_SETTINGS`. Update: bump versions and tag in the Dockerfile and `images.yml`, then the digest in values.

- **Bot user** `bot-readonly` (group `readonly`: view on every ruleset, no password). API tokens, 1 year (expire
  2027-12-04), only in OpenBao: `cluster/mcp/inventree` (gateway target `inventree`) and `cluster/kicad/inventree` (KiCad).
  New token: InvenTree admin > Users > bot-readonly > API tokens, paste it into OpenBao.
- **MCP**: gateway target `inventree` (read-only tools; the plugin has no write tools yet). Upstream
  `http://inventree.inventree.svc:8000/plugin/inventree-mcp/mcp/`, header `Authorization: Token <key>`.
- **KiCad**: the shared KiCad desktop gets a second HTTP symbol library `InvenTree`
  (`http://inventree.inventree.svc:8000/plugin/kicad-library-plugin`; :8000 = gunicorn, the nginx on :80 drops other Host headers). It shows only categories mapped in
  InvenTree admin > KiCad Categories (`/admin/inventree_kicad/`). A Mac KiCad can't reach it yet (Cloudflare Access).
- **manage.py shell gotcha**: InvenTree skips its user/group signals in `manage.py shell`. A user or group created
  there has no profile/owner (later errors like "User has no profile"); create them in the UI, or call
  `Owner.create(obj=...)` and `UserProfile.objects.get_or_create(user=...)` yourself.
