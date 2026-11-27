#!/usr/bin/env bash
# Creates/updates the Homarr "k3s" board in the live DB (idempotent, see board-k3s.js). Needs KUBECONFIG.
# Back up first: kubectl -n homarr exec deploy/homarr -- cp /appdata/db.sqlite /appdata/db.sqlite.bak-$(date +%F)
set -euo pipefail
cd "$(dirname "$0")"
kubectl -n homarr exec -i deploy/homarr -- node - < board-k3s.js
