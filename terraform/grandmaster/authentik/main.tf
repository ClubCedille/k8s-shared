terraform {
  required_version = ">=1.14"

  backend "kubernetes" {
    # Réutiliser l’état existant pendant le renommage des ressources.
    secret_suffix = "state-formulemaster-authentik"
    namespace     = "terraform"
    config_path   = "~/.kube/config"
  }

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = "2025.12.1"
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
  grandmaster_groups = [
    "grandmaster-capitaines",
    "grandmaster-gestionnaires-beton",
    "grandmaster-users",
  ]
  grandmaster_sphere_groups = [
    "grandmaster-gestionnaires-conception",
    "grandmaster-gestionnaires-fabrication",
    "grandmaster-gestionnaires-esthetique",
    "grandmaster-gestionnaires-controle-qualite",
    "grandmaster-gestionnaires-pagayage",
    "grandmaster-gestionnaires-academique",
    "grandmaster-gestionnaires-tresorerie",
    "grandmaster-gestionnaires-evenementiel",
    "grandmaster-gestionnaires-multimedia",
  ]

  legacy_group_names = {
    for name in local.grandmaster_groups : name => replace(name, "grandmaster-", "formulemaster-")
  }
  grandmaster_group_matches = {
    for name, legacy_name in local.legacy_group_names : name => concat(
      data.authentik_groups.grandmaster[name].groups,
      data.authentik_groups.grandmaster[legacy_name].groups,
    )
  }
}

data "authentik_groups" "grandmaster" {
  for_each      = toset(concat(local.grandmaster_groups, values(local.legacy_group_names)))
  name          = each.key
  include_users = false
}

resource "authentik_group" "grandmaster_sphere" {
  for_each = toset(local.grandmaster_sphere_groups)
  name     = each.key
}

data "authentik_flow" "grandmaster_authorization" {
  slug = "default-provider-authorization-implicit-consent"
}

data "authentik_flow" "grandmaster_invalidation" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_outpost" "grandmaster_embedded" {
  name = "authentik Embedded Outpost"
}

resource "authentik_provider_proxy" "grandmaster" {
  name                  = "GrandMaster"
  mode                  = "proxy"
  external_host         = "https://grandmaster.etsmtl.club"
  internal_host         = "http://grandmaster.canoe-grandmaster.svc.cluster.local:3000"
  authorization_flow    = data.authentik_flow.grandmaster_authorization.id
  invalidation_flow     = data.authentik_flow.grandmaster_invalidation.id
  intercept_header_auth = false
}

resource "authentik_application" "grandmaster" {
  name               = "GrandMaster"
  slug               = "grandmaster"
  protocol_provider  = authentik_provider_proxy.grandmaster.id
  policy_engine_mode = "any"
}

resource "authentik_policy_binding" "grandmaster" {
  for_each = local.grandmaster_group_matches

  target = authentik_application.grandmaster.uuid
  group  = try(one(each.value).pk, null)
  order  = index(local.grandmaster_groups, each.key)

  lifecycle {
    precondition {
      condition     = length(each.value) == 1
      error_message = "Authentik doit contenir exactement un groupe nommé ${each.key} ou ${local.legacy_group_names[each.key]}."
    }
  }
}

resource "authentik_policy_binding" "grandmaster_sphere" {
  for_each = authentik_group.grandmaster_sphere

  target = authentik_application.grandmaster.uuid
  group  = each.value.id
  order  = length(local.grandmaster_groups) + index(local.grandmaster_sphere_groups, each.key)
}

resource "authentik_outpost_provider_attachment" "grandmaster" {
  outpost           = data.authentik_outpost.grandmaster_embedded.id
  protocol_provider = authentik_provider_proxy.grandmaster.id

  # Le proxy n'accepte les requêtes qu'après la configuration des groupes autorisés.
  depends_on = [
    authentik_policy_binding.grandmaster,
    authentik_policy_binding.grandmaster_sphere,
  ]
}
