# Identity and roles (proposal)

Status: **proposal for discussion** (carried over from the old repo, with the merged identity work: role conditions on every gateway target). Entra is shared between both clusters, so nothing needs re-applying for the new cluster except new hostnames and apps. Facts marked "verified" were read from Microsoft Learn / agentgateway docs / the v1.7.0 CRDs on 2026-11-26; "unverified" means not tested on this cluster.

Goal: Entra (Microsoft 365 Business Premium, which includes Entra ID P1) is the one directory, including external guests. People sign up themselves, get nothing until someone approves, and then get exactly the MCP targets (and read/write tier) they need. Everyone brings their own Claude account; the gateway only authenticates and authorizes.

## a) Directory: Entra workforce tenant, B2B guests, self-service sign-up

- Keep the existing workforce tenant (`access-entra` runbook of the old repo). External people become **B2B guests** (userType Guest) in it.
- Self-service sign-up: enable `Entra ID > External Identities > External collaboration settings > Enable guest self-service sign up via user flows`, then `External Identities > User flows > New user flow` (verified, [Microsoft Learn](https://learn.microsoft.com/en-us/entra/external-id/self-service-sign-up-user-flow)).
- Identity providers for guests (verified, [identity providers](https://learn.microsoft.com/en-us/entra/external-id/identity-providers)): Entra work/school accounts (default, no setup), Microsoft accounts (add in the user flow, no setup), email one-time passcode (some setup), Google (needs an OAuth app at Google; secret in `~/.config`), Facebook (sign-up flows only). Proposal: Microsoft account + Entra + email one-time passcode, Google optional. The B2B Learn pages do not name a per-user price for these providers; the External ID MAU pricing (first 50,000 MAU free, per Microsoft pricing page, not re-verified here) is far above this use, but confirm on the pricing page before relying on it.
- The user flow is attached to **apps, not to the tenant**: `User flow > Use > Applications > Add application`. Only apps built by us qualify (not SharePoint/Teams). Attach `MCP Gateway (k3s)`; later `Part-DB (k3s)` if guests should see it in My Apps.
- A new guest lands with **no group and no app role**. The app has "Assignment required" on, so the guest cannot even get a token: no access by default. (Hardening to verify: set guest invite settings to "Guests have limited access" so they can't enumerate the directory.)
- Approval = add the guest to a group (the group carries the app roles, see b). Manual first: Entra admin center > Users > pick the guest > Groups. Later, a small approval page, sketch only:
  - an owner-only page (behind Cloudflare Access) lists guests with no assignment (`GET /users?$filter=userType eq 'Guest'`, minus those with `appRoleAssignments`);
  - a button calls Graph `POST /groups/{id}/members/$ref` , using an app registration with `GroupMember.ReadWrite.All` and a secret in OpenBao;
  - notification via the sign-up form's email attribute.
  Not built; do manually until the number of requests hurts.

## b) Groups and roles

**Roles** (app roles on `MCP Gateway (k3s)`, one per target, plus a write tier where the target has write tools). Value in the token claim `roles`:

| Role | Meaning |
|---|---|
| `mcp.mslearn`, `mcp.partdb`, `mcp.github`, `mcp.wiki`, `mcp.rancher`, `mcp.grafana` (`mcp.kicad` and `mcp.pcbtools` exist in Entra but have no gateway target until KiCad returns) | target visible, read tools |
| `mcp.partdb.write`, `mcp.github.write`, `mcp.kicad.write`, `mcp.pcbtools.write`, `mcp.wiki.write` | write tools of that target |
| `mcp.admin` (existing) | everything, incl. `rancher` |
| `mcp.access` (existing, **compat**) | all targets except `rancher`, today's behaviour; drop after migration |
| later: `mcp.logseq` | owner-only Logseq target |

The list lives in one array in `scripts/entra-roles.sh`; a new target is one line there plus one `condition` in `gateway.yaml`. Note a `.write` role does not imply the read role (CEL checks are independent): assign both.

**Groups** are what people join: `pcb-team` (existing), `pcb-editors` (read + write on pcb targets), `k3s-admins` (existing), `owner-only` (Logseq, rancher-level things).

**Licence (verified, [Learn](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/assign-user-or-group-access-portal)):** group-based app role assignment needs Entra ID P1 or P2. The tenant has Microsoft 365 Business Premium, which includes P1, so **assigning roles to groups is the default** (the old cluster already did this for `pcb-team` / `k3s-admins`). Nested groups do not inherit assignments: assign to the group people are direct members of.

- Assign roles to groups: `scripts/entra-roles.sh --apply --assign group=pcb-team role=mcp.partdb`. People join groups, nothing else.
- P1 also gives **dynamic groups** (membership rules, e.g. by `userType`, domain or attribute), usable for automatic membership of e.g. a team domain; guests stay unassigned by default, so use rules only for trusted domains.
- `--assign user=<upn|object id>` exists for one-off exceptions only (e.g. a single guest who needs `mcp.partdb.write`).
- Group membership claim (`groups`) as alternative: also works (group claim in the token), but the claim has an overage limit (200 groups, then a link instead) and Part-DB/gateway would match on group GUIDs. App roles are cleaner; not recommended.

## c) microsoftgraph/group-membership-management (GMM)

Evaluated from its [README](https://github.com/microsoftgraph/group-membership-management): it syncs Entra group membership from sources (other groups, SQL, HR data) into destination groups and Teams at enterprise scale. It deploys Azure Functions, Service Bus, SQL Server, Key Vault, App Configuration, Log Analytics/Application Insights, optionally Data Factory, via Bicep, and needs an Azure subscription. The README states no cost.

**Verdict: no.** It solves synchronising thousands of memberships from authoritative sources; we have a handful of people and one source of truth (the Entra admin). It requires an Azure subscription (our tenant runs with `az login --allow-no-subscriptions`) and several billable services (SQL, Service Bus, Functions) for a task a 20-line script covers. It does not solve the actual blocker either (group-to-app-role assignment is already available with P1). Revisit only if membership must be derived from an external system.

## d) Identity to the MCP backends

Verified in the docs ([templating language / transformations](https://agentgateway.dev/docs/kubernetes/1.6.x/documentation/traffic-management/transformations/templating-language/)) and the v1.7.0 CRDs (`helm template` of `agentgateway-crds` v1.7.0):

- `AgentgatewayPolicy.spec.traffic.transformation.request.set[]` takes `{name, value}` where `value` is a CEL expression, and the `jwt` variable (claims of the validated token) is available, e.g. `value: 'default(jwt.preferred_username, "")'`. So forwarding claims as headers is **supported at HTTP level**.
- **Not verified**: whether a route-level request transformation is applied to the upstream requests the gateway makes to each MCP target when it fans out (virtual MCP), and `AgentgatewayPolicy` has no per-target scoping of it. Also a transformation on the route would send the header to *every* target, including third parties (`learn.microsoft.com`, `api.githubcopilot.com`): a privacy leak. The risk is why this is **not configured** in this change.
- Test plan before enabling: a policy on the `mcp-backend` (if `backend`-level transformation is accepted there) setting `x-mcp-user-oid` / `x-mcp-user-upn` from `jwt.oid` / `jwt.preferred_username` (guests: `preferred_username` is `name_ext@tenant`, `oid` is stable and preferable), then watch the headers arriving at an in-cluster target (`partdb`, `pcbtools`) with a debug echo. Whitelist: only in-cluster targets may receive them. If not possible per target, the alternative is a per-user token exchange (below) instead of headers.
- Backends must not trust such headers from anyone but the gateway: they are in-cluster ClusterIP services, add a NetworkPolicy allowing only the gateway pod.

## e) Per-service identity (today everything runs as a bot)

| Service | Today | Target |
|---|---|---|
| Part-DB | gateway uses Part-DB user `mcp-bot` (token) | Per-user access is already possible directly at `/mcp` via Part-DB OAuth with SAML SSO (existing). For the gateway path, either (1) map `x-mcp-user-upn` to a Part-DB user in a small proxy that holds per-user Part-DB API tokens (OpenBao), or (2) keep `mcp-bot` and log the caller via headers (audit only). Pragmatic: (2) first. Part-DB SAML roles (`partdb.admin` / `partdb.editor`) stay separate from MCP roles, ideally derive both from the same group. |
| GitHub | fine-grained token of the owner, commits as owner | A **GitHub App** with user-to-server tokens ("on behalf of user", the user authorizes once): commits and PRs carry the user's identity. Needs the user's GitHub login mapped to the Entra user and a token store; GitHub's remote MCP server must accept user tokens per request (unverified). Interim: bot token + `Co-authored-by` trailers from the caller's UPN. |
| pcbtools | one workspace, bearer token | Per-user workspace directories keyed by `oid` (from the forwarded header, d), git publish with the user's name/email. Needs the krt-mcp server to read the header: small change in that stream. |
| Logseq (later) | n/a | Owner-only: role `mcp.logseq`, target `condition` only for it, no write tier needed beyond owner. |

## f) Migration and owner actions

1. Review this proposal .
2. Merge this PR: the gateway accepts new roles OR the old ones, nothing changes for current users.
3. `scripts/entra-roles.sh` (dry-run), review the output, then `--apply`: adds the missing app roles (existing roles untouched, never removes).
4. Assign: `--assign group=pcb-team role=mcp.partdb` etc.
5. Enable guest self-service sign-up and create the user flow, attach `MCP Gateway (k3s)` (portal; Graph `authenticationFlowsPolicy` could be scripted later).
6. Test with a fresh guest: no token without assignment; after assignment only the assigned targets show up; Part-DB write tools hidden without `mcp.partdb.write` (needs the compat role removed to see the effect).
7. Remove `mcp.access` from the conditions and from `mcp-tool-authz` (TODO in `gateway.yaml`), unassign `mcp.access` from `pcb-team`.
8. Optional: header forwarding test (d), per-service identity (e).

Owner decisions needed: which guest identity providers; who approves; whether `mcp.access` (everything but rancher) is split into explicit per-target roles for `pcb-team`.

## g) Part-DB admin via Entra group (Philip)

Decision (owner, 2026-11-27): Part-DB admin rights for Philip come from an Entra **group**, not from a per-user assignment.
- Group: `grp-app-partdb-admin` (**placeholder name**, confirm before creating). Philip is a member.
- App role: `partdb.admin` on the Entra enterprise app "Part-DB (k3s)" (also a placeholder: if a different value is wanted, `SAML_ROLE_MAPPING` in `apps/partdb/values.yaml` must change in the same PR). The group is assigned to that app role (group-based assignment, Entra ID P1).
- `SAML_ROLE_MAPPING` already maps `partdb.admin` to Part-DB group 1 (admins), re-applied on every login ([partdb](partdb.md)). So after the assignment Philip logs in via SSO and shows as admin; nothing in Part-DB is edited by hand.
- Same pattern for later apps: one `grp-app-<app>-<role>` group per app role, so rights are group memberships only ("Atlas-ready": Entra SSO with app roles).
- Entra changes only through scripted, dry-run-first steps (`scripts/entra-roles.sh` for the MCP gateway roles; the Part-DB enterprise app roles are managed in the portal or Graph, owner OK first).
