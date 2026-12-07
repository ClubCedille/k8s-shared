terraform {
  required_version = ">=1.14"
  backend "kubernetes" {
    secret_suffix = "state-coder"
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
  app_slug     = "coder"
  app_name     = "Coder"
  namespace    = "coder"
  hostname     = "coder.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/coder-oidc-secret"
}

# Coder's group sync needs a `groups` claim, which the shared module does not
# add by default.
resource "authentik_property_mapping_provider_scope" "groups" {
  name       = "coder-scope-groups"
  scope_name = "groups"
  expression = "return {\"groups\": [group.name for group in user.ak_groups.all()]}"
}

module "oidc" {
  source = "../../modules/authentik-oidc-app"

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
    authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "vault_kv_secret" "coder_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

moved {
  from = random_password.coder_client_secret
  to   = module.oidc.random_password.client_secret[0]
}

moved {
  from = authentik_provider_oauth2.coder
  to   = module.oidc.authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.coder
  to   = module.oidc.authentik_application.application
}
