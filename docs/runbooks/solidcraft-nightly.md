# SolidCraft nightly

Upstream's newest nightly build of [SolidCraft](solidcraft.md) at https://solidcraft-nightly.gedicke.dev, for trying
new features before they reach a release. Bundle `apps/solidcraft-nightly`, Cloudflare Access app (pcb-team) like the
stable instance. The stable instance (`apps/solidcraft`, digest-pinned) is unaffected.

- **Designs are per hostname:** browser storage (OPFS) belongs to the origin, so designs made on the nightly are not
  visible on the stable instance and the other way round. Move them with File > Save / Open (`.sc` files). A nightly
  may write files an older stable release cannot open.
- **Build:** upstream publishes nightlies only as GitHub pre-releases (tags like `v0.53.0-nightly.20261202.184.1`),
  never as an image. `.github/workflows/solidcraft-nightly.yml` runs daily at 06:30 UTC (upstream's nightly appears
  around 05:40-06:00 UTC) and on demand (Actions > solidcraft-nightly > Run workflow). It lists upstream's releases,
  takes the newest non-draft one whose tag contains `-nightly.` (by creation time), checks out that tag and builds
  upstream's own `packaging/docker/Dockerfile` (Rust to WASM with trunk, served by nginx-unprivileged on 8080). It
  pushes `ghcr.io/kicadaiplayground/solidcraft-nightly:nightly` and `:<upstream tag>`. If `:<upstream tag>` is already
  in the registry, the run skips the build. A cold build takes 30-55 minutes.
- **Rollout:** the CronJob `nightly-restart` (08:30 UTC) runs `kubectl rollout restart deployment/solidcraft-nightly`;
  with `imagePullPolicy: Always` the new pod pulls the current `:nightly`. Its ServiceAccount may only `get` and
  `patch` that one Deployment. Restart by hand: `kubectl -n solidcraft-nightly create job --from=cronjob/nightly-restart restart-now`.
- **Pin exception:** every other image is pinned by tag and digest. This one runs the moving `:nightly` tag on purpose:
  the instance exists to follow upstream daily, and a digest bump PR every day would be noise. The risk (a broken
  nightly) only hits this instance. To freeze it on a known build, set the image to
  `ghcr.io/kicadaiplayground/solidcraft-nightly:<upstream tag>@sha256:<digest>` (the run summary prints it) and
  suspend the CronJob.
- **Pause:** suspend the rollout with `spec.suspend: true` on the CronJob in git (Fleet would undo a `kubectl patch`),
  and/or disable the workflow (Actions > solidcraft-nightly > ... > Disable workflow, or
  `gh workflow disable solidcraft-nightly.yml -R KiCadAIPlayground/k3s-platform`).
- **First run (owner):** GHCR creates the package `solidcraft-nightly` as **private**, and the cluster pulls without
  credentials, so the pod stays in `ImagePullBackOff` until the owner sets the package to Public (GitHub org >
  Packages > solidcraft-nightly > Package settings > Change visibility). Start the first build by hand with
  Run workflow instead of waiting for the schedule.
- **Alternative:** upstream also publishes `ghcr.io/tangency-labs/solidcraft-web:edge`, built from every push to their
  `main`. Tracking `:edge` would need no build here, but it moves several times a day and is not the gated nightly.
