# Cloudflare Zero Trust Access as code: who may open which hostname. DNS and tunnel routes are NOT here: the tunnel
# controller creates them from each Ingress. Rule: an Ingress may only manage DNS (lose disable-dns-management) once its
# hostname has an Access app here, or the app has its own login (Homarr, Grafana, NetBox, Wiki.js).
#
#   export CLOUDFLARE_API_TOKEN=$(cat ~/.config/cloudflare-opentofu-token)   # scripts/tokens/cloudflare.sh opentofu
#   tofu -chdir=infra/cloudflare init && tofu -chdir=infra/cloudflare plan
#
# shortcut: local state (infra/cloudflare/terraform.tfstate, gitignored, holds no secrets), move to a remote backend
# (S3 on Hetzner Object Storage with the CNPG bucket) once a second person runs tofu.
terraform {
  required_version = ">= 1.8"
  required_providers {
    cloudflare = { source = "cloudflare/cloudflare", version = "5.28.1" }
  }
}

provider "cloudflare" {} # token from CLOUDFLARE_API_TOKEN

locals {
  account_id = "da9f89c5303349038985963b97198cf2"
  entra_idp  = "b5754880-bab8-46be-b638-c4a4187c3355" # Access identity provider "Entra ID" (azureAD)
  groups = {
    pcb-team   = "282ad923-8639-47b1-940d-a07d45723b8d" # Entra group object ids
    k3s-admins = "333ed3b5-3c04-4c3f-93e1-c4dff36c157f"
  }
  # hostname => app name, policy (key of local.groups), visible in the App Launcher
  apps = {
    "kicad.gedicke.dev"              = { name = "KiCad GUI", group = "pcb-team" }
    "docs.gedicke.dev"               = { name = "Wiki (docs)", group = "pcb-team" }
    "logseq.gedicke.dev"             = { name = "Logseq desktop", group = "k3s-admins" } # personal notes
    "notes.gedicke.dev"              = { name = "Logseq web app", group = "k3s-admins" }
    "code.gedicke.dev"               = { name = "code-server", group = "k3s-admins" }
    "openbao.gedicke.dev"            = { name = "OpenBao UI", group = "k3s-admins" } # second layer in front of OpenBao's own login
    "architecture.gedicke.dev"       = { name = "Architecture (LikeC4)", group = "pcb-team" }
    "landscape.gedicke.dev"          = { name = "Landscape", group = "pcb-team" }
    "site.gedicke.dev"               = { name = "Docs site (MkDocs Material)", group = "pcb-team" }
    "zensical.gedicke.dev"           = { name = "Docs site (Zensical)", group = "pcb-team" }
    "solidcraft.gedicke.dev"         = { name = "SolidCraft (3D CAD)", group = "pcb-team" }
    "solidcraft-nightly.gedicke.dev" = { name = "SolidCraft nightly", group = "pcb-team" }
    "d2.gedicke.dev"                 = { name = "D2 playground", group = "pcb-team" }
    "massing.gedicke.dev"            = { name = "Massing (BIM)", group = "pcb-team" }
    "inventree.gedicke.dev"          = { name = "InvenTree", group = "pcb-team" } # plus its own Entra SSO
    "agentgateway.gedicke.dev"       = { name = "agentgateway UI (MCP gateway)", group = "k3s-admins" } # UI has no login
    # Not here on purpose: kroki.gedicke.dev (stateless renderer, readers' browsers load diagram images from it directly),
    # and apps with their own Entra login: homarr, netbox, grafana, mcp (gateway validates Entra JWTs).
  }
}

resource "cloudflare_zero_trust_access_policy" "allow" {
  for_each   = local.groups
  account_id = local.account_id
  name       = "allow-${each.key}"
  decision   = "allow"
  include    = [{ azure_ad = { id = each.value, identity_provider_id = local.entra_idp } }]
}

resource "cloudflare_zero_trust_access_application" "app" {
  for_each                  = local.apps
  account_id                = local.account_id
  name                      = each.value.name
  domain                    = each.key
  type                      = "self_hosted"
  session_duration          = "168h"
  allowed_idps              = [local.entra_idp]
  auto_redirect_to_identity = true
  app_launcher_visible      = true
  policies                  = [{ id = cloudflare_zero_trust_access_policy.allow[each.value.group].id, precedence = 1 }]
}

# Adopt what was created by hand before this file existed.
import {
  to = cloudflare_zero_trust_access_policy.allow["pcb-team"]
  id = "da9f89c5303349038985963b97198cf2/f51318de-3d83-4bd9-a733-925617fb8172"
}
import {
  to = cloudflare_zero_trust_access_policy.allow["k3s-admins"]
  id = "da9f89c5303349038985963b97198cf2/c121ab82-ffe5-4e70-a809-aa497f6e977e"
}
import {
  to = cloudflare_zero_trust_access_application.app["kicad.gedicke.dev"]
  id = "accounts/da9f89c5303349038985963b97198cf2/480e4aa5-e31b-4798-b6c5-a940149fa654"
}
import {
  to = cloudflare_zero_trust_access_application.app["docs.gedicke.dev"]
  id = "accounts/da9f89c5303349038985963b97198cf2/edc6a48a-8e9f-4d9f-950a-81429f29c829"
}
