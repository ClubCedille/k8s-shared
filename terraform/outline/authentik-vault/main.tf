terraform {
  required_version = ">=1.14"
  backend "kubernetes" {
    secret_suffix = "state-outlinewiki"
    namespace     = "terraform"
    config_path   = "~/.kube/config"
  }

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = "2026.5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "3.8.1"
    }
    vault = {
      source  = "hashicorp/vault"
      version = "5.9.0"
    }
  }
}

provider "authentik" {
  url   = "https://auth.etsmtl.club"
  token = var.AUTHENTIK_API_TOKEN
}

provider "vault" {
  address          = "https://vault.etsmtl.club"
  skip_child_token = true
}

locals {
  clubs = jsondecode(file("${path.module}/clubs.json"))

  # Icônes des applications Authentik, gérées dans Terraform pour qu'un
  # apply ne les remette pas à null.
  outline_icons = {
    capra   = "https://www.clubcapra.com/assets/Capra_Cercle_Full-da0fa544.png"
    conjure = "https://conjure.etsmtl.ca/favicon.ico"
    dci     = "https://dciets.com/img/blason_dci.png"
    piranha = "https://lh7-us.googleusercontent.com/sitesv-images-rt/APXyLQc3ggcPY08YXWFHkZaAY6sio81SJU5vsslhy00-pM12Q8RKIJlacNzwDgCnnulBQT2_iAdeEdCW--qaRs_6oAmSjJxdKPZsiZfFM_8aJPv7SM_gkSvExw9NEi1yWRv2Q92E4tps5vTIIJj62BJCgnfLunND2W7kEsiIm0gUZaA-ibR2wKnGPzuw8GBn4nfSwomP2iqieV7HIrj1n2CiLutNDd67lyMwOoD_7DD1=w1280"
  }
}

data "authentik_property_mapping_provider_scope" "offline_access" {
  managed = "goauthentik.io/providers/oauth2/scope-offline_access"
}

module "oidc" {
  source   = "../../modules/authentik-oidc-app"
  for_each = toset(local.clubs)

  app_slug     = "outlinewiki-${each.key}"
  app_name     = "Wiki ${each.key}"
  redirect_uri = "https://wiki.${each.key}.etsmtl.club/auth/oidc.callback"

  grant_types = ["authorization_code", "refresh_token"]
  meta_icon   = lookup(local.outline_icons, each.key, null)

  extra_property_mappings = [
    data.authentik_property_mapping_provider_scope.offline_access.id,
  ]
}

resource "random_id" "outline_secret_key" {
  for_each    = toset(local.clubs)
  byte_length = 32
}

resource "random_id" "outline_utils_secret" {
  for_each    = toset(local.clubs)
  byte_length = 32
}

resource "vault_kv_secret" "outline-secrets" {
  for_each = toset(local.clubs)

  path = "kv/data/${each.key}-outlinewiki/default/outline-secrets"

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc[each.key].client_id
    OIDC_CLIENT_SECRET = module.oidc[each.key].client_secret
    SECRET_KEY         = random_id.outline_secret_key[each.key].hex
    UTILS_SECRET       = random_id.outline_utils_secret[each.key].hex
    DATABASE_URL       = "postgres://${var.db_user}:${var.db_password}@postgresql-outline-${each.key}-rw.${each.key}-outlinewiki.svc.cluster.local:5432/outline"
  })
}

resource "vault_kv_secret" "outline-postgresql" {
  for_each = toset(local.clubs)

  path = "kv/data/${each.key}-outlinewiki/default/outline-postgresql"

  data_json = jsonencode({
    username = var.db_user
    password = var.db_password
  })
}

moved {
  from = random_password.outline_client_secret["capra"]
  to   = module.oidc["capra"].random_password.client_secret[0]
}

moved {
  from = random_password.outline_client_secret["chinook"]
  to   = module.oidc["chinook"].random_password.client_secret[0]
}

moved {
  from = random_password.outline_client_secret["conjure"]
  to   = module.oidc["conjure"].random_password.client_secret[0]
}

moved {
  from = random_password.outline_client_secret["dci"]
  to   = module.oidc["dci"].random_password.client_secret[0]
}

moved {
  from = random_password.outline_client_secret["integrale"]
  to   = module.oidc["integrale"].random_password.client_secret[0]
}

moved {
  from = random_password.outline_client_secret["piranha"]
  to   = module.oidc["piranha"].random_password.client_secret[0]
}

moved {
  from = authentik_provider_oauth2.outline_provider["capra"]
  to   = module.oidc["capra"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_provider_oauth2.outline_provider["chinook"]
  to   = module.oidc["chinook"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_provider_oauth2.outline_provider["conjure"]
  to   = module.oidc["conjure"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_provider_oauth2.outline_provider["dci"]
  to   = module.oidc["dci"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_provider_oauth2.outline_provider["integrale"]
  to   = module.oidc["integrale"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_provider_oauth2.outline_provider["piranha"]
  to   = module.oidc["piranha"].authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.outline_app["capra"]
  to   = module.oidc["capra"].authentik_application.application
}

moved {
  from = authentik_application.outline_app["chinook"]
  to   = module.oidc["chinook"].authentik_application.application
}

moved {
  from = authentik_application.outline_app["conjure"]
  to   = module.oidc["conjure"].authentik_application.application
}

moved {
  from = authentik_application.outline_app["dci"]
  to   = module.oidc["dci"].authentik_application.application
}

moved {
  from = authentik_application.outline_app["integrale"]
  to   = module.oidc["integrale"].authentik_application.application
}

moved {
  from = authentik_application.outline_app["piranha"]
  to   = module.oidc["piranha"].authentik_application.application
}
