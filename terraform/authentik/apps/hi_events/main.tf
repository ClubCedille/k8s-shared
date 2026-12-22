locals {
  app_slug     = "hi-events"
  app_name     = "Hi.Events"
  namespace    = "hi-events"
  hostname     = "events.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/hi-events-oidc-secret"
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/sso/callback"

  grant_types   = ["authorization_code", "refresh_token"]
  signing_key   = true
  email_mapping = "verified"
  meta_icon     = "https://avatars.githubusercontent.com/u/148843671?s=200&v=4"
}

resource "vault_kv_secret" "hi_events_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    SSO_OIDC_CLIENT_ID     = module.oidc.client_id
    SSO_OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

