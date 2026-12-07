terraform {
  required_version = ">=1.14"

  backend "kubernetes" {
    secret_suffix = "state-coroot"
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
  app_slug     = "coroot"
  app_name     = "Coroot"
  namespace    = "coroot"
  hostname     = "coroot.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/coroot-oidc-secret"
}

module "oidc" {
  source = "../../modules/authentik-oidc-app"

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

moved {
  from = random_password.coroot_client_secret
  to   = module.oidc.random_password.client_secret[0]
}

moved {
  from = authentik_provider_oauth2.coroot
  to   = module.oidc.authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.coroot
  to   = module.oidc.authentik_application.application
}
