# k3s upgrades

Bundle `apps/k3s-upgrades`: two system-upgrade-controller Plans in namespace `system-upgrade` (the controller hetzner-k3s
installed; Rancher's own controller in `cattle-system` only watches its namespace and stays idle).

- **What:** k3s patch releases from the `v1.36` channel (https://update.k3s.io/v1-release/channels), applied automatically
  between 02:00 and 05:00 Europe/Berlin. Server first (cordon, k3s restarts in place, the API is gone for about a minute),
  then the burst workers one by one (drained first; their pods wait as Pending or the autoscaler adds a node meanwhile).
- **Never automatic:** minor versions. Rancher 2.15.3 certifies k3s 1.34-1.36. For 1.37: check the Rancher support matrix,
  upgrade Rancher first if needed, then change the channel URL in `plans.yaml` (both Plans) in a PR.
- **Do not use `hetzner-k3s upgrade`** here: it creates Plans `k3s-server`/`k3s-agent` that would race these.

Check: `kubectl -n system-upgrade get plans` (column LATEST shows the resolved version),
`kubectl -n system-upgrade get jobs`, `kubectl get nodes` (VERSION).
Pause: remove `apps/k3s-upgrades` from `fleet/gitrepo.yaml` (Fleet deletes the Plans; a running upgrade job finishes).
