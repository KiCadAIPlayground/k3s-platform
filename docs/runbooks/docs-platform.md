# Docs platform: Wiki.js + MkDocs + D2 + LikeC4 + landscape

One content repo, `KiCadAIPlayground/wiki` (Markdown), read by two tools:

- **Wiki.js 3.6.1** at `docs.gedicke.dev`: editing UI, Entra login, git sync both ways, built-in MCP at `/_mcp`.
- **MkDocs** at `site.gedicke.dev`: static site built from the same files (`apps/docs-site`).

Diagrams and architecture come from this repo (`k3s-platform`): `architecture/` (LikeC4 model), `landscape/` (landscape2 data), `apps/d2` (cluster diagram).
The content rules are in the wiki repo itself: `meta/conventions.md` (PR KiCadAIPlayground/wiki#1). This page does not repeat them in full; it adds the build side.

## Map

| Piece | Where | Output |
|---|---|---|
| Wiki.js settings | `scripts/wiki-bootstrap.sh` | reproducible Wiki.js config (settings live in its DB) |
| Scoped docs-MCP credentials | `scripts/wiki-scope.sh` | group + bot + expiring token + gateway YAML |
| MkDocs site | `apps/docs-site` (+ `builder/` image, `builder/mkdocs.yml`) | `site.gedicke.dev` |
| Cluster diagram | `apps/d2` (CronJob, `image/`) | `assets/diagrams/cluster/` in the wiki repo |
| Architecture model | `architecture/` | LikeC4 views in the site, SVGs in the wiki repo |
| LikeC4 MCP | `apps/likec4` | HTTP MCP behind the gateway |
| Landscape | `landscape/` + `apps/landscape` | `landscape.gedicke.dev` |

## Decision: MkDocs + Material, not Zensical (checked 2026-11-27)

- `mkdocs-material` 9.8.2 (released 2026-11-19) is still maintained, but its end of life is announced: **2027-05-05**, with critical fixes until then. MkDocs itself is 1.6.1.
- Zensical 0.1.3 is the successor by the same team and reads `mkdocs.yml`, but its documented plugin list has **no `d2` (mkdocs-d2-plugin) and no `likec4` (mkdocs-likec4)**, and no `awesome-pages` (it lists `awesome-nav` instead). Our three needs (D2, LikeC4, nav) would break.
- So: MkDocs 1.6.1 + Material 9.8.2 + `mkdocs-d2-plugin` 1.7.0 + `mkdocs-likec4` 1.2.2 + `mkdocs-awesome-pages-plugin` 2.10.1, all pinned in `apps/docs-site/builder/requirements.txt`. Tested: the image builds, the wiki PR content builds, D2 and LikeC4 render.
- Re-check before May 2027: does Zensical support the two plugins by then? Until that decision, `NO_MKDOCS_2_WARNING=1` silences the end-of-life banner in the builder log.
- Only direct dependencies are pinned. TODO: a hash-locked requirements file (pip-compile) in CI.

## How the site is built

`apps/docs-site` is one Deployment with two containers sharing an emptyDir:

1. **builder** (`apps/docs-site/builder/Dockerfile`, build.sh loop, every 5 minutes): clones the wiki repo and `k3s-platform` (token from OpenBao via ExternalSecret, read by a `GIT_ASKPASS` helper, never in argv), assembles `docs_dir` = wiki checkout + `architecture/`, copies `home.md` to `index.md` if there is no `index.md`, renders diagrams, runs `mkdocs build`, then flips a `current` symlink atomically. A failed build keeps the old site.
2. **nginx-unprivileged** (pinned by digest) serves `/site/current` on 8080. Service is ClusterIP; the Ingress (`ingressClassName: cloudflare-tunnel`) gives the hostname, the tunnel controller makes route + DNS.

The builder image is built in CI later (not built by Fleet): `docker build -t ghcr.io/kicadaiplayground/docs-builder:1.0.0 apps/docs-site/builder`. Pin the digest in `docs-site.yaml` after the first push.

`mkdocs.yml` is the template, `apps/docs-site/builder/mkdocs.yml`. It lives here and NOT in the wiki repo, because Wiki.js git sync imports every non-page file as an attachment. It reaches the pod as a ConfigMap (kustomize `configMapGenerator`). Edit it by pull request; no image rebuild needed.

Nav: the plugin `awesome-pages` is on. Without `.pages` files, nav is the folder tree with `title` from front matter, alphabetical. A Wiki.js-written page appears in the site automatically after the next sync + build (up to ~10 minutes).

### Owner actions for the site

- Create the read-only GitHub token (fine-grained PAT or App token, `contents:read` on `wiki` and `k3s-platform`) and store it: `bao kv put -mount=secret cluster/docs-site/git token=@<file mode 600>`.
- Put **Cloudflare Access (Entra login)** in front of `site.gedicke.dev` (and `landscape.gedicke.dev`). Without it both are public.
- Optional: a second token `push-token` (contents:write on the wiki repo) enables the builder to commit rendered diagram SVGs; uncomment the second `data` entry in the ExternalSecret.

## Content conventions (short form)

Authoritative: `meta/conventions.md` in the wiki repo. In one list:

- Every page has YAML front matter: `title`, `description`, `published`, `date`, `tags` (a YAML **list**), `editor: markdown`, `dateCreated`. Then `# <title>` as the first line.
- Links between pages are **relative and end in `.md`**. No Wiki.js absolute paths like `/en/platform/x`.
- Images and files live under `assets/`; diagram sources and renders under `assets/diagrams/`.
- Folder pages are `index.md`; the Wiki.js home page is `home.md` (the builder copies it to `index.md`). File names: lowercase, ASCII, `-`.
- No Wiki.js-only syntax (blocks, `{.class}`, page scripts).
- `README.md` at the root is for GitHub readers; it is excluded from the site.
- No secrets, ever.

**Why Wiki.js-written pages stay MkDocs-compatible:** `wiki-bootstrap.sh` sets git storage to `localePrefix: false` (files at the repo root, not `en/...`), `sitePrefix: false`, `mapReadmeToHome: false`, `stripLeadingH1: false`. Wiki.js then writes `<path>.md` with the front matter above, which MkDocs reads as is. Pulls are authoritative including deletes: push access to the repo is write access to the wiki.

## Diagrams

### D2

- In Markdown: a ```` ```d2 ```` fence. MkDocs renders it (`mkdocs-d2-plugin`). Wiki.js shows it as code, so put a link to the rendered SVG below it: `![cluster](assets/diagrams/cluster/cluster.svg)`.
- D2 sources as files: `assets/diagrams/<name>.d2`. The builder renders each to `<name>.svg` next to it, and, if `push-token` exists, commits the SVGs to the wiki repo, so Wiki.js shows them (git sync imports them as assets).
- **Cluster diagram:** `apps/d2` CronJob (every 6 h) runs k8s-d2 (`k8sdd` v0.6.1, our fork `KiCadAIPlayground/k8s-d2`) then `d2` 0.9.0 and commits `cluster.d2` + `cluster.svg` into `assets/diagrams/cluster/` of the wiki repo. RBAC is read-only, **no secrets**. k8s-d2 lists Secrets (it counts them) and fails on Forbidden, so the image applies `apps/d2/image/forbidden-secrets.patch` (Forbidden counts as 0). Remove the patch when upstream or the fork has the change.
  Owner action: a GitHub token with `contents:write` on the wiki repo only → `bao kv put -mount=secret cluster/d2/wiki-token token=@<file>`. Image built in CI from `apps/d2/image`.
- **D2 MCP: what it is.** `d2 mcp` is a subcommand of the `d2` binary (docs: d2lang.com/tour/mcp). It speaks **stdio only** (source: `d2cli/mcp_transport.go`; flags `--root <dir>`, `--no-ui`, `--timeout`), and it needs **d2 v0.10.0 or later, which is not released yet** (latest release is v0.9.0, 2026-09-07; the code is on `master`). So it is **not deployed** and there is no `mcp.d2` gateway target. Local use, once 0.10 is out: `claude mcp add --transport stdio d2 -- d2 mcp` (add `--root <diagrams dir>` to let it read local files). Until then, build from source: `go install github.com/d2lang/d2@master`. Revisit a gateway target when a release exists (it would need a stdio-to-HTTP bridge, or an upstream HTTP mode).
- **Kroki (option only).** Wiki.js 3.6.1 has a built-in `kroki` block (`blocks/block-kroki`): a ```` ```kroki ```` fence with props `type` (including `d2`), `server` (default `https://kroki.io`), `format`. A self-hosted Kroki server would avoid sending diagrams to kroki.io. Not set up: it is Wiki.js-only syntax (MkDocs does not render it), and it conflicts with the convention above. If wanted later: a `yuzutech/kroki` Deployment (ClusterIP) and the block's `server` pointing at it.

### LikeC4

- Model: `architecture/` (`likec4.config.json`, `spec.c4`, `model.c4`, `views.c4`). Views: `landscape`, `cluster`, `identityFlow`, `mcpFlow`, `burstPool`. Validate: `npx likec4@1.61.1 validate architecture`.
- **In MkDocs:** `architecture/index.md` embeds the views with ```` ```likec4-view ```` fences (`dynamic-variant=sequence` for the flow views). `mkdocs-likec4` finds `likec4.config.json` below `docs_dir`; the builder copies `architecture/` there. The plugin runs `likec4 codegen webcomponent` and needs `likec4` + `graphviz` (both in the builder image; `use_dot: true`).
- **For Wiki.js:** the builder also runs `likec4 gen d2`, renders each view with `d2` to `assets/diagrams/architecture/<view>.svg` (and commits them with the push token). Reference them in a Wiki.js page as `![landscape](assets/diagrams/architecture/landscape.svg)`.
- **MCP:** `@likec4/mcp` 1.61.1 **does speak HTTP**: `likec4-mcp --http --port=33335` is streamable HTTP at `/mcp` (health at `/health`), binds 0.0.0.0, no auth of its own, stateless (no session id). It is stdio by default and reads `LIKEC4_WORKSPACE`. Tested: `initialize` and `tools/list` (35 tools) and `list-projects` work. Gotcha: with `--no-watch` the HTTP process exits right after start in 1.61.1 (the listener is unref()ed), so the image runs with the watcher on.
  `apps/likec4` deploys it with `architecture/` baked into the image (`apps/likec4/Dockerfile`, build context = repo root; redeploy after every model change by bumping the tag). A NetworkPolicy lets only namespace `mcp` call it.

## Landscape

`landscape/landscape.yml` + `settings.yml` + `logos/` (monogram SVGs; replace with official artwork). Categories are the CNCF landscape categories for the infrastructure, plus our own `Platform Services`. Validate and build locally:

```sh
docker run --rm -v $PWD/landscape:/l ghcr.io/cncf/landscape2@sha256:5057ec9d3a18bff4cc6479ffe22c1a76fbf7950659ccfafc8ddb341c70d8c21e \
  landscape2 validate data --data-file /l/landscape.yml
```

`apps/landscape/Dockerfile` builds the site and bakes it into nginx-unprivileged. The landscape2 image has no `1.1.0` tag on ghcr (only `latest`, which reports 1.1.0), so it is pinned by digest. No `screenshot_width` in the settings: the screenshot step needs headless Chrome.

## Scripts (Wiki.js)

Both scripts are dry-run by default, take secrets only as mode-600 files, and never print values. `--selftest` runs them against a mocked API. They use the Wiki.js REST API under `/_api` (verified against requarks/wiki tag 3.6.1).

```sh
kubectl -n docs port-forward svc/wiki 3080:80 &
export WIKI_URL=http://localhost:3080 WIKI_ADMIN_PASSWORD_FILE=<file> ENTRA_TENANT_ID=... ENTRA_CLIENT_ID=... \
       ENTRA_CLIENT_SECRET_FILE=<file> WIKI_GIT_SSH_KEY_FILE=<file> WIKI_OWNER_EMAILS=johannes@gedicke.dev BAO_ADDR=...
scripts/wiki-bootstrap.sh            # dry run
scripts/wiki-bootstrap.sh --apply --import-all
scripts/wiki-scope.sh platform platform --ttl 30d --apply   # scoped write credential, prints gateway YAML
scripts/wiki-scope.sh platform platform --revoke --apply
```

Git auth for the wiki repo: SSH deploy key with write access (default; key content is stored in Wiki.js's DB as a sensitive prop) or `WIKI_GIT_AUTH=basic` with a fine-grained PAT. Both come from OpenBao or the owner's password manager; the script reads a file.

Facts the scripts rely on (and the open points): see the header of each script. Tokens: a personal token can only be created by the bot user itself (admin routes reject tokens), so the scripts log in as the bot with a generated password that is kept in OpenBao (`bot-password`). Page rules use match `SUBTREE`. Verify in W2/W3 on the live instance: page rules bind MCP tokens (write outside the prefix must fail), and which read scopes make the read-only tools appear (`mcp:read` + `pages:read` + `navigation:read` + `glossary:read` + `comments:read` assumed).

## Integration after the scaffold merge

- `fleet/gitrepo.yaml` paths: `apps/docs-site`, `apps/d2`, `apps/likec4`, `apps/landscape`. Check the `dependsOn` bundle name in `apps/docs-site/fleet.yaml` and `apps/d2/fleet.yaml` against the GitRepo name.
- `apps/mcp-gateway` targets (host/port/path are the Services above):
  - `likec4`: condition `"mcp.likec4" in jwt.roles || "mcp.admin" in jwt.roles`, host `likec4-mcp.likec4.svc.cluster.local`, port 33335, path `/mcp`, `StreamableHTTP`, no auth policy.
  - `wiki`: unchanged (read-only token now comes from `scripts/wiki-bootstrap.sh`, OpenBao `secret/cluster/mcp/wiki`; ExternalSecret `wiki-mcp-token` with `remoteRef.key: cluster/mcp/wiki`).
  - `wiki-<scope>`: printed by `scripts/wiki-scope.sh` (condition `"mcp.wiki.write" in jwt.roles || "mcp.admin" in jwt.roles`).
- Entra: app roles `mcp.likec4` and `mcp.wiki.write` (dry-run script first).
- CI: build and push the four images (`docs-builder`, `k8s-d2-render`, `likec4-mcp`, `landscape`), then pin digests in the manifests.
- Owner actions: the tokens above, Cloudflare Access for `site.` and `landscape.`, and the OpenBao entries `cluster/docs-site/git`, `cluster/d2/wiki-token`, `cluster/mcp/wiki`.
