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
| Two static sites from one builder | `apps/docs-site` (+ `builder/` image, `overlay/` with `mkdocs.yml`, `mkdocs.zensical.yml`) | `site.gedicke.dev` (MkDocs+Material), `zensical.gedicke.dev` (Zensical, placeholder name) |
| Self-hosted Kroki | `apps/kroki` | `kroki.gedicke.dev` (placeholder), `kroki.kroki.svc:8000` |
| Interactive architecture site | `apps/architecture` | `architecture.gedicke.dev` (placeholder) |
| Cluster diagram | `apps/d2` (CronJob, `image/`) | `assets/diagrams/cluster/` in the wiki repo |
| Architecture model | `architecture/` | LikeC4 views in the site, SVGs in the wiki repo |
| LikeC4 MCP | `apps/likec4` | HTTP MCP behind the gateway |
| Landscape | `landscape/` + `apps/landscape` | `landscape.gedicke.dev` |

## Two sites, side by side (owner decision 2026-11-27)

Both are built from the same content (wiki repo + `architecture/`) by one builder, in one pod, served by one nginx with two server blocks (8080 and 8081, two Services, two Ingresses).

| | **A: `site.gedicke.dev`** | **B: `zensical.gedicke.dev`** (placeholder name) |
|---|---|---|
| Generator | MkDocs 1.6.1 + Material 9.8.2 | Zensical 0.1.3 |
| Config | `overlay/mkdocs.yml` | `overlay/mkdocs.zensical.yml` (same format, no plugins, relative `docs_dir`/`site_dir`) |
| D2 | `mkdocs-d2-plugin` renders the ```` ```d2 ```` fence | pre-rendered to SVG, fence replaced by an `<img>` |
| LikeC4 | `mkdocs-likec4`: interactive embeds (pan, zoom, click) | pre-rendered view SVGs plus a link to `architecture.gedicke.dev` |
| Kroki blocks (Wiki.js syntax) | not rendered | rendered through our Kroki at build time |
| Nav | folders + front matter titles; `awesome-pages` for optional `.pages` | folders + front matter titles |
| Maturity | Material **end of life 2027-05-05** (critical fixes until then); MkDocs 1.6.1 is the last 1.x | 0.1.x, young; its documented plugin list has no d2/likec4/awesome-pages, which is why diagrams are pre-rendered |

Why one image, not two: the git clone, the shared D2/LikeC4 pre-render and the shell glue are the same; the two Python toolchains sit in separate venvs (`/opt/venv-mkdocs`, `/opt/venv-zensical`), so pins cannot clash. Cost: image size. Python deps are hash-locked (`requirements-*.txt` compiled from `requirements-*.in` with pip-compile, installed with `--require-hashes`); npm uses `package-lock.json` + `npm ci`. Compile the Python locks inside the base image (Debian's Python 3.11) or the pins will not install.

Both builds were run on the 32 pages of KiCadAIPlayground/wiki main (34 HTML pages each, nav and images present). Zensical needed relative `docs_dir`/`site_dir` inside the config's own directory (build.sh copies the config next to the working copy) and no plugins beyond `search` and `tags`.

**Retiring one later:** delete its Ingress + Service (+ the nginx server block) and its build block in `build.sh`; drop its venv, lock files and config from the image. Site B has no plugin dependency; site A is the one with a hard end of life (Material, May 2027). Decide by then which stays; if A stays after May 2027, pin Material and accept no further fixes. `NO_MKDOCS_2_WARNING=1` silences the MkDocs 2 banner in the builder log.

## How the sites are built

`apps/docs-site` is one Deployment with two containers sharing an emptyDir:

1. **builder** (`apps/docs-site/builder`, `build.sh`, every 5 minutes; read-only GitHub token via ExternalSecret and a `GIT_ASKPASS` helper, never in argv or a URL):
   1. clones the wiki repo and `k3s-platform`, assembles `docs-src` = wiki checkout + `architecture/` (`home.md` is copied to `index.md` if missing);
   2. **shared pre-render:** `*.d2` files under `assets/diagrams/` and every LikeC4 view (`likec4 gen d2`, then `d2`) become SVGs under `assets/diagrams/`;
   3. site A: `mkdocs build` on a copy (fences stay, plugins draw them);
   4. site B: `prerender.py` on another copy replaces ```` ```d2 ````, `::block-kroki{type="d2"}` + ```` ```kroki ```` (through `KROKI_URL`; d2 locally) and ```` ```likec4-view ```` fences by SVG images under `assets/diagrams/auto/` (content-addressed), then `zensical build`;
   5. each site is published by flipping a `current` symlink; a failed build keeps the previous site.
2. **nginx-unprivileged** (pinned by digest): 8080 serves `/site/mkdocs/current`, 8081 serves `/site/zensical/current`.

Images are built in CI later (Fleet does not build): `docker build -t ghcr.io/kicadaiplayground/docs-builder:1.1.0 apps/docs-site/builder`. **Digests are pinned after CI's first push** (the five first-party images; third-party bases are pinned by digest already).

Config reaches the pod as a ConfigMap (kustomize `configMapGenerator`); edit by pull request, no image rebuild. The configs live here, not in the wiki repo: Wiki.js git sync would import them as attachments.

### Optional: commit rendered diagram SVGs to the wiki repo

`apps/docs-site/overlay/push-job.yaml` (not in `kustomization.yaml`): a suspended CronJob running the same image with `MODE=push` and its **own** Secret `docs-site-push` (write token), so the serving builder never holds write access. It renders the D2 and LikeC4 SVGs and commits them under `assets/diagrams/` (not `auto/`), so Wiki.js shows them via git sync.

### Owner actions for the sites

- Read-only GitHub token (fine-grained PAT or App token, `contents:read` on `wiki` and `k3s-platform`): `bao kv put -mount=secret cluster/docs-site/git token=@<file mode 600>`.
- **Cloudflare Access (Entra)** in front of `site.`, `zensical.`, `architecture.`, `landscape.` and `kroki.gedicke.dev`; otherwise they are public. All Ingresses carry `disable-dns-management: "true"`: delete the annotation (PR) when the owner moves a hostname. `zensical.`, `architecture.` and `kroki.` are placeholder names.
- Optional: the write token for the push job (`cluster/docs-site/push`).

## Content conventions (short form)

Authoritative: `meta/conventions.md` in the wiki repo. In one list:

- Every page has YAML front matter: `title`, `description`, `published`, `date`, `tags` (a YAML **list**), `editor: markdown`, `dateCreated`. Then `# <title>` as the first line.
- Links between pages are **relative and end in `.md`**. No Wiki.js absolute paths like `/en/platform/x`.
- Images and files live under `assets/`; diagram sources and renders under `assets/diagrams/`.
- Folder pages are `index.md`; the Wiki.js home page is `home.md` (the builder copies it to `index.md`). File names: lowercase, ASCII, `-`.
- No Wiki.js-only syntax (blocks, `{.class}`, page scripts).
- `README.md` at the root is for GitHub readers; it is excluded from the site.
- No secrets, ever.
- **Kroki blocks must name our server.** Every ```` ```kroki ```` fence needs `::block-kroki{type="d2" server="https://kroki.gedicke.dev"}` on the previous non-blank line; without `server=` the reader's browser sends the diagram source to the public kroki.io. `scripts/lint-wiki-kroki.sh <wiki checkout>` enforces it; the docs-site builder runs it before every build and does not publish a new site while it fails. Add this rule to `meta/conventions.md` in the wiki repo.

**Why Wiki.js-written pages stay MkDocs-compatible:** `wiki-bootstrap.sh` sets git storage to `localePrefix: false` (files at the repo root, not `en/...`), `sitePrefix: false`, `mapReadmeToHome: false`, `stripLeadingH1: false`. Wiki.js then writes `<path>.md` with the front matter above, which MkDocs reads as is. Pulls are authoritative including deletes: push access to the repo is write access to the wiki.

## Diagrams

### D2

- In Markdown: a ```` ```d2 ```` fence. MkDocs renders it (`mkdocs-d2-plugin`). Wiki.js shows it as code, so put a link to the rendered SVG below it: `![cluster](assets/diagrams/cluster/cluster.svg)`.
- D2 sources as files: `assets/diagrams/<name>.d2`. The builder renders each to `<name>.svg` next to it, and the optional push job (see above) commits the SVGs to the wiki repo, so Wiki.js shows them (git sync imports them as assets).
- **Cluster diagram:** `apps/d2` CronJob (every 6 h) runs k8s-d2 (`k8sdd` v0.6.1, our fork `KiCadAIPlayground/k8s-d2`) then `d2` 0.9.0 and commits `cluster.d2` + `cluster.svg` into `assets/diagrams/cluster/` of the wiki repo. RBAC is read-only, **no secrets and no configmaps**. k8s-d2 lists both (to count them) and fails on Forbidden, so the image applies `apps/d2/image/forbidden-secrets.patch` (Forbidden counts as 0); the source is fetched by commit SHA. NetworkPolicy: no ingress, egress DNS + API server + GitHub 443. Remove the patch when upstream or the fork has the change.
  Owner action: a GitHub token with `contents:write` on the wiki repo only → `bao kv put -mount=secret cluster/d2/wiki-token token=@<file>`. Image built in CI from `apps/d2/image`.
- **D2 MCP: what it is.** `d2 mcp` is a subcommand of the `d2` binary (docs: d2lang.com/tour/mcp). It speaks **stdio only** (source: `d2cli/mcp_transport.go`; flags `--root <dir>`, `--no-ui`, `--timeout`), and it needs **d2 v0.10.0 or later, which is not released yet** (latest release is v0.9.0, 2026-09-07; the code is on `master`). So it is **not deployed** and there is no `mcp.d2` gateway target. Local use, once 0.10 is out: `claude mcp add --transport stdio d2 -- d2 mcp` (add `--root <diagrams dir>` to let it read local files). Until then, build from source: `go install github.com/d2lang/d2@master`. Revisit a gateway target when a release exists (it would need a stdio-to-HTTP bridge, or an upstream HTTP mode).
- **Kroki: self-hosted (`apps/kroki`).** Image `yuzutech/kroki` 0.37.1 (core only: it renders D2 itself, tested; mermaid/bpmn/excalidraw need companion containers and are not deployed). ClusterIP, NetworkPolicy ingress from `docs-site` (the builder) and `cloudflare-tunnel` (browsers), no egress.
  **How Wiki.js 3.6.1 uses it (source `blocks/block-kroki`):** there is **no global Kroki setting**. The block is drawn by the *reader's browser* as `<img src="{server}/{type}/svg/{deflated source}">`; `server` is a prop of each block and defaults to `https://kroki.io`. Consequences: (a) `wiki-bootstrap.sh` cannot set it; (b) the server must be reachable from browsers (hence the Ingress, behind Cloudflare Access); (c) every block must name our server: `::block-kroki{type="d2" server="https://kroki.gedicke.dev"}` followed by a ```` ```kroki ```` fence. A block without `server=` sends its source to kroki.io: the wiki content guide must say so. TODO(verify): whether Wiki.js offers a per-site default for the server (none found in the 3.6.1 backend or frontend).
  Kroki blocks are Wiki.js-only syntax; MkDocs ignores them, Zensical renders them at build time (`prerender.py`). The wiki conventions prefer plain ```` ```d2 ```` fences, which Wiki.js shows as code.

### LikeC4

- Model: `architecture/` (`likec4.config.json`, `spec.c4`, `model.c4`, `views.c4`). Views: `landscape`, `cluster`, `mcpNamespace`, `identityFlow`, `mcpFlow`, `burstPool` (keep views free of parent+child edges: Graphviz fails with `trouble in init_rank`). Validate: `npx likec4@1.61.1 validate architecture`.
- **Interactive site (`apps/architecture`):** `likec4 build --use-hash-history architecture` served by nginx-unprivileged at `architecture.gedicke.dev` (placeholder; deep links `/#/view/<id>`), NetworkPolicy ingress only from the tunnel connector. Docs pages keep pre-rendered SVGs and link to it.
- **In MkDocs (site A):** `architecture/index.md` embeds the views with ```` ```likec4-view ```` fences (`dynamic-variant=sequence` for the flow views). `mkdocs-likec4` finds `likec4.config.json` below `docs_dir`; the builder copies `architecture/` there. The plugin runs `likec4 codegen webcomponent` and needs `likec4` + `graphviz` (both in the builder image; `use_dot: true`).
- **For Wiki.js and site B:** the shared pre-render runs `likec4 gen d2` and renders each view with `d2` to `assets/diagrams/architecture/<view>.svg` (committed by the push job if enabled). Reference them in a Wiki.js page as `![landscape](assets/diagrams/architecture/landscape.svg)`.
- **MCP:** `@likec4/mcp` 1.61.1 **does speak HTTP**: `likec4-mcp --http --port=33335` is streamable HTTP at `/mcp` (health at `/health`), binds 0.0.0.0, no auth of its own, stateless (no session id). It is stdio by default and reads `LIKEC4_WORKSPACE`. Tested: `initialize` and `tools/list` (35 tools) and `list-projects` work. Gotcha: with `--no-watch` the HTTP process exits right after start in 1.61.1 (the listener is unref()ed), so the image runs with the watcher on.
  `apps/likec4` deploys it with `architecture/` baked into the image (npm via lockfile; `apps/likec4/Dockerfile`, build context = repo root; redeploy after every model change by bumping the tag). A NetworkPolicy lets only namespace `mcp` call it.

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

- `fleet/gitrepo.yaml` paths: `apps/docs-site`, `apps/kroki`, `apps/d2`, `apps/likec4`, `apps/architecture`, `apps/landscape`. `dependsOn` uses `k3s-platform-apps-external-secrets` (as in PR #1).
- `apps/mcp-gateway` targets (host/port/path are the Services above):
  - `likec4`: condition `"mcp.likec4" in jwt.roles || "mcp.admin" in jwt.roles`, host `likec4-mcp.likec4.svc.cluster.local`, port 33335, path `/mcp`, `StreamableHTTP`, no auth policy.
  - `wiki`: read-only token from `scripts/wiki-bootstrap.sh`, OpenBao `secret/cluster/mcp/wiki` (ExternalSecret `wiki-mcp-token`, `remoteRef.key: cluster/mcp/wiki`; `eso-mcp.hcl` allows `cluster/mcp/wiki` and `cluster/mcp/wiki-*`).
  - `wiki-<scope>`: not in git until needed. `scripts/wiki-scope.sh <scope> <prefix> --apply` prints the target and ExternalSecret (condition `"mcp.wiki.write" in jwt.roles || "mcp.admin" in jwt.roles`); add them to `apps/mcp-gateway/gateway.yaml` and `secrets.yaml` by PR.
- Entra: app roles `mcp.likec4` and `mcp.wiki.write` (dry-run script first).
- CI: build and push the five first-party images (`docs-builder`, `k8s-d2-render`, `likec4-mcp`, `landscape`, `architecture-site`), then pin digests in the manifests.
- Owner actions: the tokens above, Cloudflare Access for the five hostnames, OpenBao entries `cluster/docs-site/git`, `cluster/d2/wiki-token`, `cluster/mcp/wiki`, optional `cluster/docs-site/push`.
