terraform {
  required_version = ">= 1.14"

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = ">= 2026.5.0"
    }
  }
}

locals {
  hostname      = "renovate.cedille.club"
  internal_host = "http://renovate-operator.renovate-operator.svc.cluster.local:8081"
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

# Le groupe exec-cedille est généré par le root central (terraform/authentik
# groups.tf, pour_each sur data/clubs.yaml) ; on le référence en lecture seule.
data "authentik_group" "exec_cedille" {
  name          = "exec-cedille"
  include_users = false
}

resource "authentik_provider_proxy" "renovate" {
  name                  = "Renovate"
  mode                  = "proxy"
  external_host         = "https://${local.hostname}"
  internal_host         = local.internal_host
  authorization_flow    = data.authentik_flow.authorization.id
  invalidation_flow     = data.authentik_flow.invalidation.id
  intercept_header_auth = false
}

resource "authentik_application" "renovate" {
  name               = "Renovate"
  slug               = "renovate"
  protocol_provider  = authentik_provider_proxy.renovate.id
  policy_engine_mode = "any"
}

# Seuls les membres de exec-cedille peuvent atteindre l'UI -- la liaison est
# appliquée au niveau applicatif Authentik (authentik_policy_binding), pas
# seulement côté UI.
resource "authentik_policy_binding" "renovate_access" {
  target = authentik_application.renovate.uuid
  group  = data.authentik_group.exec_cedille.id
  order  = 0
}

resource "authentik_outpost_provider_attachment" "renovate" {
  outpost           = data.authentik_outpost.embedded.id
  protocol_provider = authentik_provider_proxy.renovate.id

  # Le proxy n'accepte les requêtes qu'après la configuration du groupe autorisé.
  depends_on = [authentik_policy_binding.renovate_access]
}
