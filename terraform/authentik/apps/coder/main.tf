locals {
  app_slug     = "coder"
  app_name     = "Coder"
  namespace    = "coder"
  hostname     = "coder.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/coder-oidc-secret"
}

# Coder's group sync needs a `groups` claim. The mapping is shared and managed
# by the central terraform/authentik root.
data "authentik_property_mapping_provider_scope" "groups" {
  name = "cedille-scope-groups"
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/api/v2/users/oidc/callback"

  grant_types            = ["authorization_code", "refresh_token"]
  signing_key            = true
  email_mapping          = "verified"
  access_token_validity  = "hours=12"
  refresh_token_validity = "days=30"
  meta_icon              = "https://avatars.githubusercontent.com/u/95932066?s=200&v=4"

  extra_property_mappings = [
    data.authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "vault_kv_secret" "coder_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

