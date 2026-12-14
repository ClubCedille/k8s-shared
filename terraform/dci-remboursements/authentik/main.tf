terraform {
  required_version = ">=1.14"

  backend "kubernetes" {
    secret_suffix = "state-dci-remboursements-authentik"
    namespace     = "terraform"
    config_path   = "~/.kube/config"
  }

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = "2026.5.0"
    }
  }
}

variable "AUTHENTIK_API_TOKEN" {
  type      = string
  sensitive = true
}

provider "authentik" {
  url   = "https://auth.etsmtl.club"
  token = var.AUTHENTIK_API_TOKEN
}

locals {
  hostname      = "remboursements.dciets.com"
  internal_host = "http://frontend.dci-remboursements.svc.cluster.local:80"
}

data "authentik_flow" "authorization" {
  slug = "default-provider-authorization-implicit-consent"
}

data "authentik_flow" "invalidation" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_outpost" "embedded" {
  name = "authentik Embedded Outpost"
}

# Groupe créé dans le root terraform/authentik (voir groups.tf).
data "authentik_group" "summercamp_chal_designers" {
  name          = "summercamp-chal-designers"
  include_users = false
}

resource "authentik_provider_proxy" "dci_remboursements" {
  name                  = "DCI Remboursements"
  mode                  = "proxy"
  external_host         = "https://${local.hostname}"
  internal_host         = local.internal_host
  authorization_flow    = data.authentik_flow.authorization.id
  invalidation_flow     = data.authentik_flow.invalidation.id
  intercept_header_auth = false
}

resource "authentik_application" "dci_remboursements" {
  name               = "DCI Remboursements"
  slug               = "dci-remboursements"
  protocol_provider  = authentik_provider_proxy.dci_remboursements.id
  policy_engine_mode = "any"
}

resource "authentik_policy_binding" "summercamp_chal_designers_access" {
  target = authentik_application.dci_remboursements.uuid
  group  = data.authentik_group.summercamp_chal_designers.id
  order  = 0
}

resource "authentik_outpost_provider_attachment" "dci_remboursements" {
  outpost           = data.authentik_outpost.embedded.id
  protocol_provider = authentik_provider_proxy.dci_remboursements.id

  # Le proxy n'accepte les requêtes qu'après la configuration du groupe autorisé.
  depends_on = [authentik_policy_binding.summercamp_chal_designers_access]
}
