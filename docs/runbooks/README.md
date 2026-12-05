# Runbooks

- [fleet](fleet.md): GitOps with Fleet, deploy key, adding an app
- [openbao](openbao.md): secrets, ESO, policies, snapshot restore on the new cluster
- [tokens](tokens.md): credential inventory, rotation
- [identity](identity.md): Entra roles, groups, guests (includes Part-DB admin group)
- [mcp-gateway](mcp-gateway.md): agentgateway, targets, Entra login
- [dns](dns.md): hostnames from Ingress, tunnel controller, per-hostname cutover
- [cnpg](cnpg.md): CloudNativePG, pgvector image, S3 backups
- [rancher](rancher.md), [k3s-upgrades](k3s-upgrades.md), [partdb](partdb.md), [inventree](inventree.md), [code-server](code-server.md), [homarr](homarr.md), [netbox](netbox.md) (also the "add an app" walkthrough), [logseq](logseq.md), [monitoring](monitoring.md)
- [kicad](kicad.md): shared KiCad desktop, kicad-mcp, krt-mcp
- [solidcraft](solidcraft.md): browser 3D CAD; [solidcraft-nightly](solidcraft-nightly.md): upstream nightly next to it
- [d2-playground](d2-playground.md): browser D2 editor and renderer (d2.gedicke.dev)
- [massing](massing.md): browser IFC/BIM editor (massing.gedicke.dev), Postgres + SeaweedFS S3
- [renovate](renovate.md): update PRs for images, charts, k3s, Actions (Mend-hosted Renovate)
- [cloudflare-access](cloudflare-access.md): who may open which hostname (OpenTofu)
- [claude-runner](claude-runner.md): self-hosted Claude Code environment, egress proxy, owner steps, drain

Fresh cluster: [../bootstrap.md](../bootstrap.md).

## SELinux and shared RWO volumes
The nodes run AlmaLinux 9 with SELinux **enforcing** (k3s `selinux: true`). When a pod mounts a volume, the kernel relabels it with that pod's random MCS level (`s0:cNNN,cMMM`). Two pods that mount the **same ReadWriteOnce PVC** (possible on one node) get different levels, so the newer pod relabels the volume and the older one is locked out (permission denied, no error in the manifest).

Rule: every pod that shares an RWO PVC sets the same fixed level, `securityContext.seLinuxOptions.level`, on the pod or the container:

| App | Pods sharing the volume | Level |
|---|---|---|
| `apps/kicad` | desktop (`kicad`), `krt-mcp`, the `kicad-apps-N` Job | `s0:c271,c828` |
| `apps/homarr` | Homarr and its bootstrap Job | `s0:c312,c947` |

- Pick a new unique pair per app (the two numbers are arbitrary, 0 to 1023, different from the table), keep it in every manifest that mounts the volume, and note it here.
- Symptom of a mismatch: `Permission denied` on files that exist, right after a second pod (often a Job) started. Check with `ls -Z` inside the pod, or `ausearch -m avc` on the node.
- A volume used by one pod only needs nothing.
