locals {
  app_slug          = "inventree"
  app_name          = "InvenTree"
  access_group      = "club-comets"
  namespace         = "comets-inventree"
  hostname          = "inventree.prodv2.cedille.club"
  issuer_url        = "https://auth.etsmtl.club/application/o/${local.app_slug}/"
  sso_secret_path   = "kv/data/${local.namespace}/default/inventree-sso"
  admin_secret_path = "kv/data/${local.namespace}/default/inventree-admin"
}

resource "random_password" "inventree_admin_password" {
  length           = 32
  special          = true
  override_special = "!-_="
}

resource "vault_kv_secret" "inventree_admin" {
  path = local.admin_secret_path

  data_json = jsonencode({
    INVENTREE_ADMIN_USER     = "admin"
    INVENTREE_ADMIN_PASSWORD = random_password.inventree_admin_password.result
    INVENTREE_ADMIN_EMAIL    = var.inventree_admin_email
  })
}

data "authentik_group" "comets" {
  name          = local.access_group
  include_users = false
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/accounts/authentik/login/callback/"

  grant_types     = ["authorization_code", "refresh_token"]
  signing_key     = true
  email_mapping   = "verified"
  meta_launch_url = "https://${local.hostname}"
  open_in_new_tab = true
  meta_icon       = "https://avatars.githubusercontent.com/u/26612639?s=280&v=4"
}

resource "authentik_policy_binding" "inventree_comets_access" {
  target = module.oidc.application_uuid
  group  = data.authentik_group.comets.id
  order  = 0
}

resource "vault_kv_secret" "inventree_sso" {
  path = local.sso_secret_path

  data_json = jsonencode({
    providers = jsonencode({
      openid_connect = {
        APPS = [
          {
            provider_id = "authentik"
            name        = "Authentik"
            client_id   = module.oidc.client_id
            secret      = module.oidc.client_secret

            settings = {
              server_url         = local.issuer_url
              fetch_userinfo     = true
              oauth_pkce_enabled = true
            }
          },
        ]
      }
    })
  })
}

