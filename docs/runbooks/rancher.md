# Rancher

https://rancher.gedicke.dev, installed by hand with Helm (`apps/rancher/values.yaml`, docs/bootstrap.md step 3), because
Fleet runs inside Rancher.

## Login

- **Entra ID (AzureAD), normal login.** Entra app **Rancher** (client id `7a3a8cef-261c-4d56-b623-71b3ca670636`,
  Graph permission Directory.Read.All with admin consent, assignment required: k3s-admins, pcb-team).
  - k3s-admins -> global role `admin`, pcb-team -> `user` (GlobalRoleBindings in `apps/rancher-auth`, Fleet).
  - Client secret: OpenBao `secret/cluster/rancher/azuread` -> ExternalSecret -> `cattle-global-data/azureadconfig-applicationsecret`.
- **Local `admin`, break-glass only.** Password in OpenBao `secret/cluster/rancher/admin`. Reset without anyone seeing it:
  `kubectl -n cattle-system exec <rancher pod> -c rancher -- reset-password`, captured straight into
  `bao kv put -mount=secret cluster/rancher/admin username=admin password=-` (as done on 2026-12-02).

## AuthConfig (once per install, not in Fleet)

Rancher writes into the AuthConfig `azuread` itself, so it is set with kubectl instead of the UI wizard (the wizard would
need the admin's own Microsoft login). Needs the Secret above to exist first.

```bash
T=e32ddde1-023a-4b9b-8224-04d7968fc9d1
kubectl patch authconfigs.management.cattle.io azuread --type merge -p "{
 \"enabled\": true, \"accessMode\": \"unrestricted\", \"tenantId\": \"$T\",
 \"applicationId\": \"7a3a8cef-261c-4d56-b623-71b3ca670636\",
 \"applicationSecret\": \"cattle-global-data:azureadconfig-applicationsecret\",
 \"endpoint\": \"https://login.microsoftonline.com/\", \"graphEndpoint\": \"https://graph.microsoft.com\",
 \"tokenEndpoint\": \"https://login.microsoftonline.com/$T/oauth2/v2.0/token\",
 \"authEndpoint\": \"https://login.microsoftonline.com/$T/oauth2/v2.0/authorize\",
 \"deviceAuthEndpoint\": \"https://login.microsoftonline.com/$T/oauth2/v2.0/devicecode\",
 \"rancherUrl\": \"https://rancher.gedicke.dev/verify-auth-azure\"}"
```

`accessMode: unrestricted` is fine because Entra's assignment requirement already limits who can sign in. Check:
`curl -s https://rancher.gedicke.dev/v3-public/authProviders | jq -r '.data[].id'` lists `azuread`.

## Rotate the Entra secret

`scripts/entra-app.sh --name Rancher --redirect https://rancher.gedicke.dev/verify-auth-azure --secret-file <600 file>
--role rancher.admin=k3s-admins --role rancher.user=pcb-team --rotate --apply`, then
`tr -d '\n' < <file> | bao kv patch -mount=secret cluster/rancher/azuread client_secret=-` and delete the file. ESO syncs
within the hour.
