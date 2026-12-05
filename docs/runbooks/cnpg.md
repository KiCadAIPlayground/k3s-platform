# CloudNativePG (Postgres platform)

One operator, one `Cluster` per app, backups to Hetzner Object Storage. Replaces the Postgres StatefulSets and the dump CronJobs of the old cluster (NetBox, Wiki.js). Later consumers: Atlas.

## Pieces
| Bundle | What | Version |
|---|---|---|
| `apps/cert-manager` | only for the barman plugin's mTLS certificates | chart v1.21.3 |
| `apps/cnpg` | operator, namespace `cnpg-system` | chart `cloudnative-pg` 0.29.2 (operator 1.30.2) |
| `apps/cnpg-barman-plugin` | barman-cloud plugin (base backups + WAL archiving to S3) | chart `plugin-barman-cloud` 0.9.0 (plugin v0.16.0) |
| `apps/netbox/overlay/cnpg.yaml` | `Cluster netbox-db` (db and owner `netbox`) | |
| `apps/wikijs/overlay/cnpg.yaml` | `Cluster wiki-db` (db and owner `wiki`, schema `wiki`) | |

The `Cluster` objects sit in the app bundle, next to the app's namespace and secrets; the operator bundle only has to exist first (`dependsOn`).

## Image and pgvector
`ghcr.io/cloudnative-pg/postgresql:18.7-standard-trixie@sha256:1abcfd1c...` (pinned by digest in the two `cnpg.yaml` files). The CNPG **standard** images ship pgvector, PGAudit, failover slots and all locales (documented in `cloudnative-pg/postgres-containers`, README "Standard Images"); the `minimal` ones do not. To use it in a database: `CREATE EXTENSION vector;` as superuser, or declaratively with a `Database` resource (`spec.extensions`). Not enabled by default: NetBox and Wiki.js do not need it; Atlas will. Alternative for newer extension versions: CNPG extension images (`postgres-extensions-containers/pgvector`) mounted via `spec.postgresql.extensions`, needs Kubernetes ImageVolume.

## Storage and credentials
- `storageClass: hcloud-retain` on the Cluster (10Gi, the Hetzner minimum): deleting the Cluster or PVC leaves the volume.
- CNPG generates the application credentials into Secret `<cluster>-app` (keys `username`, `password`, `uri`, ...). Apps read that Secret: NetBox `netbox-db-app` / key `password`, Wiki.js `wiki-db-app` / key `uri`. Services: `<cluster>-rw`, `<cluster>-ro`. Nothing about Postgres passwords is in OpenBao.
- NetBox connects with `sslmode=require` (encrypted, CA not verified). Wiki.js connects without TLS: the chart would mount the whole `<cluster>-ca` Secret, which also holds the CA private key.

## Backups (prepared, OFF)
Files per app: `overlay/cnpg-backup.yaml` (ExternalSecret `cnpg-s3`, `ObjectStore`, daily `ScheduledBackup` at 02:00 UTC, retention 30d) and `overlay/cnpg-backup-patch.yaml` (adds the plugin as WAL archiver to the Cluster). They are commented out in `overlay/kustomization.yaml` because without credentials WAL archiving fails and WAL fills the volume. `kubectl kustomize` renders both states (checked).

Enable, in this order (owner actions marked):
1. **Owner:** create a Hetzner Object Storage bucket in `hel1` (Cloud Console, Object Storage) and an S3 credential pair.
2. **Owner:** `bao kv put -mount=secret cluster/cnpg/s3 access_key_id=- secret_access_key=-` is not possible with two stdin values; use a 600 file per value: `bao kv put -mount=secret cluster/cnpg/s3 access_key_id=@<file> secret_access_key=@<file>`. Never type the values into chat or the shell history.
3. PR: replace `REPLACE_BUCKET` in both `cnpg-backup.yaml` files (endpoint `https://hel1.your-objectstorage.com` is preset; the sidecar env `AWS_REQUEST_CHECKSUM_CALCULATION=when_required` works around Hetzner's S3 not accepting recent SDK checksums), uncomment the `cnpg-backup.yaml` resource and the `patches` block in both `kustomization.yaml` files, merge.
4. Verify: `kubectl -n netbox get objectstore,scheduledbackup,backup`; trigger one: `kubectl -n netbox create -f - <<< '{"apiVersion":"postgresql.cnpg.io/v1","kind":"Backup","metadata":{"name":"manual-1"},"spec":{"cluster":{"name":"netbox-db"},"method":"plugin","pluginConfiguration":{"name":"barman-cloud.cloudnative-pg.io"}}}'`; status `completed`; objects appear under `s3://<bucket>/netbox/`.
5. Restore test (W2 checklist): a new Cluster with `bootstrap.recovery` and `externalClusters` pointing at the ObjectStore; compare row counts.

Each Cluster writes to its own prefix (`netbox/`, `wiki/`). The S3 credentials Secret `cnpg-s3` exists once per namespace; the policy `eso` (legacy, all of `cluster/`) already allows reading `cluster/cnpg/s3`.

## Operations
- Status: `kubectl cnpg status` (plugin) or `kubectl -n <ns> get cluster,pods,pvc`.
- Memory: each Cluster requests 256Mi and is limited to 512Mi (single instance). Raise `shared_buffers` only with the limit.
- Upgrade minor: bump the image tag and digest in `cnpg.yaml` (CNPG does a rolling restart). Major (18 to 19): new Cluster plus import, not in place.
- Move to more nodes later: `instances: 2` plus anti-affinity; with one always-on node there is nothing to fail over to.

## platform-db (shared, TimescaleDB + pgvector)

Bundle `apps/platform-db`: one CNPG Cluster `platform-db` (namespace `platform-db`, PG 18.7 standard image, 20 Gi hcloud-retain),
database `platform` (owner `platform`, credentials in Secret `platform-db-app`). Extensions are managed by the CNPG `Database`
resource: `timescaledb` (2.32.0, Apache 2.0 edition, from the extension image `ghcr.io/cloudnative-pg/timescaledb-oss`,
mounted via ImageVolume) and `vector` (pgvector, part of the standard image).

- Not included: compression, continuous aggregates and other Timescale License (TSL) features.
- Upgrading TimescaleDB: bump the extension image tag + digest in `platform-db.yaml` and the `version` in the `Database`
  resource together (the image must contain that version).
- Connect for a quick look: `kubectl -n platform-db exec -it platform-db-1 -- psql platform` then `\dx`.
- Backups: same as the app clusters (off until the S3 bucket exists, see above).

### App databases on platform-db

`apps/platform-db/platform-db-apps.yaml`: one database plus login role per app, currently `partdb` (InvenTree was removed 2026-12-05).
Passwords come from an ESO Password generator (generated once, never rotated by themselves) into Secrets
`platform-db-<app>` (basic-auth, `cnpg.io/reload`), which the roles in `platform-db.yaml` (`managed.roles`) use. Apps copy
their password with an ExternalSecret against the ClusterSecretStore `platform-db` (allowed namespaces: `partdb`;
one shared store: a second app namespace could read the others' passwords, so split it then).

- Add an app: a role in `managed.roles`, an ExternalSecret and a `Database` in `platform-db-apps.yaml`, its Secret name in
  the Role `eso-app-db-reader`, its namespace in the store's `conditions`.
- Rotate a password: delete `platform-db-<app>`; ESO generates a new one, CNPG updates the role, the app's ExternalSecret
  picks it up within an hour (or annotate it `force-sync`), then restart the app.
- Connection: `platform-db-rw.platform-db.svc.cluster.local:5432`, database and user = the app name.
