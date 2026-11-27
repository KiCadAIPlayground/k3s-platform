# code-server

VS Code in the browser at https://code.gedicke.dev (bundle `apps/code-server`), for the Entra group k3s-admins.

- **Login:** Cloudflare Access app `code.gedicke.dev` (OpenTofu, `infra/cloudflare/main.tf`, policy allow-k3s-admins).
  code-server runs `--auth none`. The NetworkPolicy `only-tunnel` admits only the tunnel connector, so in-cluster traffic
  cannot skip Access. Do not add a second Ingress or a NodePort.
- **Storage:** `/home/coder` on PVC `home` (hcloud-retain, 20Gi). Settings and extensions survive restarts; code belongs in git.
- **No cluster access from the terminal:** no ServiceAccount token is mounted. Use your own kubeconfig, or short-lived
  credentials from OpenBao (`kubernetes-creds/`, scripts/bao-engines.sh).
- **Update:** bump the tag and digest in `code-server.yaml`.
