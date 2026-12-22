locals {
  app_slug     = "coroot"
  app_name     = "Coroot"
  namespace    = "coroot"
  hostname     = "coroot.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/coroot-oidc-secret"
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/sso/oidc"

  signing_key     = true
  email_mapping   = "verified"
  meta_icon       = "https://coroot.com/static/img/coroot_512.png"
  meta_launch_url = "https://${local.hostname}/"
}

resource "vault_kv_secret" "coroot_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

