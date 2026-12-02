# D2 playground

Self-hosted copy of [play.d2lang.com](https://play.d2lang.com) ([d2lang/d2-playground](https://github.com/d2lang/d2-playground))
at https://d2.gedicke.dev. Bundle `apps/d2-playground`, namespace `d2-playground`.

- **What runs:** a static site on nginx-unprivileged (port 8080). Monaco editor plus D2.js, the D2 compiler and the
  Dagre/ELK/TALA layouts as WebAssembly, so compiling and rendering happen in the browser. The pod only serves files:
  no volume, no secrets, no egress. Diagrams are shared as URL parameters, so a link holds the whole diagram.
- **No third-party calls:** upstream loads `@d2lang/d2@nightly` from unpkg.com on every page load. The Dockerfile points
  that import at the bundled, lockfile-pinned D2.js (`/build/d2-fallback.js`). The Plausible analytics routes exist only
  in upstream's Vercel config and are not part of the site. Left as is: plain links in the page (GitHub, Discord,
  d2lang.com docs, icons.d2lang.com) and the "report an issue" links, which open github.com only when clicked.
- **Access:** DNS stays off (`disable-dns-management` on the Ingress) until the owner OKs the hostname; then add
  `d2-playground/d2-playground` to `scripts/ingress-cutover-done.txt`, drop the annotation, and protect the hostname with
  Cloudflare Access (`infra/cloudflare`), otherwise it is public.
- **Update:**
  1. Pick an upstream commit on `master` (upstream has no tags or releases) and set `D2_PLAYGROUND_REF` in
     `apps/d2-playground/Dockerfile`. Check that the unpkg `sed` still matches (the build fails if not).
  2. Set the new tag (`<D2.js version>-<short commit>`, from `src/js/package.json` / `yarn.lock`) in
     `.github/workflows/images.yml` and `apps/d2-playground/d2-playground.yaml`. Merge: CI builds and pushes
     `ghcr.io/kicadaiplayground/d2-playground:<tag>`.
  3. Pin the digest from the run summary (`<tag>@sha256:...`) in `d2-playground.yaml` in a follow-up PR.
- **Local test:** `docker buildx build --platform linux/amd64 --load -t d2-playground:local -f apps/d2-playground/Dockerfile apps/d2-playground`,
  then `docker run --rm --read-only --tmpfs /tmp -p 18080:8080 d2-playground:local` and open http://localhost:18080.

## New image package is private
GHCR creates a new package as private, so the first rollout ends in ImagePullBackOff. Set it public once (org packages
-> d2-playground -> Package settings -> Change visibility -> Public); anonymous pulls must answer 200 at
`https://ghcr.io/token?scope=repository:kicadaiplayground/d2-playground:pull`. Then delete the pod to skip the back-off.
