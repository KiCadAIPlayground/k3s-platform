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

## Not done yet

- **Entra SSO:** InvenTree supports Microsoft login (django-allauth). Needs an Entra app plus `global.ssoConfig`; then the
  Cloudflare Access app can go.
- **API from outside** (KiCad InvenTree plugin, scripts): Cloudflare Access blocks it; needs an Access service token or SSO.
- **Backups:** the database follows platform-db (off until the CNPG S3 bucket exists); media files live only on the volume.

## Upgrade

Bump `version` in `fleet.yaml` and the image tag plus digest in `values.yaml` together (chart `appVersion` = image tag).
Read the InvenTree release notes first: migrations run automatically at start and are not reversible.
