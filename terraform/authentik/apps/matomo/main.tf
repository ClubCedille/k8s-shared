locals {
  app_slug     = "matomo"
  app_name     = "Matomo"
  namespace    = "matomo"
  hostname     = "matomo.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/matomo-oidc-secret"
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/index.php?module=LoginOIDC&action=callback&provider=oidc"

  meta_icon = "https://avatars.githubusercontent.com/u/698038?s=200&v=4"
}

resource "vault_kv_secret" "matomo_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

