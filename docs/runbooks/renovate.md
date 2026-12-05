# Renovate (update PRs)

Mend's hosted Renovate (GitHub App "renovate", installed on the whole KiCadAIPlayground org by the owner) reads
`renovate.json` and opens pull requests for new versions. Rancher/Fleet has nothing built in for this (Fleet v0.16 has no
ImageScan any more); the system-upgrade-controller only upgrades k3s, and that version is also bumped here.

## What it updates
| What | Where | Manager |
|---|---|---|
| Container images (tag + digest) | `apps/**/*.yaml` manifests | `kubernetes` (file pattern in renovate.json) |
| Images in Helm values (`image.repository`/`tag`) | `apps/*/values.yaml` | `helm-values` |
| Helm chart versions | `apps/*/fleet.yaml` | `fleet` |
| k3s version | `apps/k3s-upgrades/plans.yaml` (`version: vX.Y.Z+k3sN`) | regex, GitHub releases of k3s-io/k3s |
| Dockerfile base images | `apps/*/image/Dockerfile` | `dockerfile` |
| GitHub Actions | `.github/workflows/` (pinned by digest) | `github-actions` |

## Rules
- **One PR per dependency, as soon as a new version is out** (owner wish 2026-12-05: no schedule, no grouping, no PR
  limit). Majors get the label `major`, k3s the label `k3s`.
- **No automerge.** A merged k3s PR upgrades the nodes in the next night window (docs/runbooks/k3s-upgrades.md);
  a merged image/chart PR rolls out via Fleet within minutes.
- Before merging: read the changelogs Renovate links, run `scripts/verify.sh` on the branch, watch the bundles after
  the merge (`kubectl -n fleet-local get bundles`). A Claude review of the PR is welcome (ask in a session, or later an
  automated review), the owner merges.
- The Dependency Dashboard issue in this repo lists everything pending, rate-limited or failing to look up.

## Not covered
- Images pulled inside scripts or Jobs rendered by hooks (claude-runner spawn hook: its own repo).
- Our own images built by images.yml (`ghcr.io/kicadaiplayground/*`): their digests change with our own builds.
