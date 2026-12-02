# k3s upgrades

Bundle `apps/k3s-upgrades`: two system-upgrade-controller Plans in namespace `system-upgrade` (the controller hetzner-k3s
installed; Rancher's own controller in `cattle-system` only watches its namespace and stays idle).

- **What:** the k3s version pinned in `plans.yaml` (`version:`), rolled out between 02:00 and 05:00 Europe/Berlin after a
  merge. A patch upgrade is a one-line PR (newest 1.36 patch: see the command in `plans.yaml`). `channel:` does not work
  here: the controller image has no CA certificates and SELinux blocks the host ones (x509 errors). Server first (cordon, k3s restarts in place, the API is gone for about a minute),
  then the burst workers one by one (drained first; their pods wait as Pending or the autoscaler adds a node meanwhile).
- **Never automatic:** minor versions. Rancher 2.15.3 certifies k3s 1.34-1.36. For 1.37: check the Rancher support matrix,
  upgrade Rancher first if needed, then bump `version` in `plans.yaml` (both Plans) in a PR.
- **Do not use `hetzner-k3s upgrade`** here: it creates Plans `k3s-server`/`k3s-agent` that would race these.

Check: `kubectl -n system-upgrade get plans` ,
`kubectl -n system-upgrade get jobs`, `kubectl get nodes` (VERSION).
Pause: remove `apps/k3s-upgrades` from `fleet/gitrepo.yaml` (Fleet deletes the Plans; a running upgrade job finishes).
