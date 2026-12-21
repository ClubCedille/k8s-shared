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
  # Ces deux groupes sont renommés par le module Authentik, qui s'applique en parallèle.
  grandmaster_group_aliases = {
    "grandmaster-capitaine-administratif" = []
    "grandmaster-capitaine-technique"     = []
    "grandmaster-gestionnaire-beton"      = ["grandmaster-gestionnaires-beton", "formulemaster-gestionnaires-beton"]
    "grandmaster-user"                    = ["grandmaster-users", "formulemaster-users"]
  }
  grandmaster_sphere_groups = [
    "grandmaster-gestionnaire-conception",
    "grandmaster-gestionnaire-fabrication",
    "grandmaster-gestionnaire-esthetique",
    "grandmaster-gestionnaire-controle-qualite",
    "grandmaster-gestionnaire-pagayage",
    "grandmaster-gestionnaire-academique",
    "grandmaster-gestionnaire-tresorerie",
    "grandmaster-gestionnaire-evenementiel",
    "grandmaster-gestionnaire-multimedia",
  ]

  directory_groups = concat(
    data.authentik_groups.directory["grandmaster"].groups,
    data.authentik_groups.directory["formulemaster"].groups,
  )
  grandmaster_group_matches = {
    for name, aliases in local.grandmaster_group_aliases : name => [
      for group in local.directory_groups : group
      if contains(concat([name], aliases), group.name)
    ]
  }
}

data "authentik_groups" "directory" {
  for_each      = toset(["grandmaster", "formulemaster"])
  search        = each.key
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
  order  = index(keys(local.grandmaster_group_aliases), each.key)

  lifecycle {
    precondition {
      condition     = length(each.value) == 1
      error_message = "Authentik doit contenir exactement un des groupes suivants : ${join(", ", concat([each.key], local.grandmaster_group_aliases[each.key]))}."
    }
  }
}

resource "authentik_policy_binding" "grandmaster_sphere" {
  for_each = authentik_group.grandmaster_sphere

  target = authentik_application.grandmaster.uuid
  group  = each.value.id
  order  = length(local.grandmaster_group_aliases) + index(local.grandmaster_sphere_groups, each.key)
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
