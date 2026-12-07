terraform {
  required_version = ">=1.14"
  backend "kubernetes" {
    secret_suffix = "state-policy-reporter"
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
  app_slug     = "policy-reporter"
  app_name     = "Policy Reporter"
  namespace    = "policy-reporter"
  hostname     = "policy-reporter.etsmtl.club"
  vault_secret = "kv/data/${local.namespace}/default/policy-reporter-oidc-secret"
}

# Seuls les membres de ce groupe peuvent atteindre l'UI externe -- la
# liaison est appliquee au niveau applicatif Authentik
# (authentik_policy_binding), pas seulement cote UI.
resource "authentik_group" "policy_reporter_users" {
  name = "policy-reporter-users"
}

# Les property mappings sont rattachees par-provider : Policy Reporter a
# besoin de sa propre copie (les membres du groupe policy-reporter-users
# sont attribues via le claim "groups", groupClaim dans le config UI).
resource "authentik_property_mapping_provider_scope" "groups" {
  name       = "policy-reporter-scope-groups"
  scope_name = "groups"
  expression = "return {\"groups\": [group.name for group in user.ak_groups.all()]}"
}

module "oidc" {
  source = "../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/callback"

  grant_types            = ["authorization_code", "refresh_token"]
  signing_key            = true
  email_mapping          = "verified"
  access_token_validity  = "hours=12"
  refresh_token_validity = "days=30"
  meta_icon              = "https://media.licdn.com/dms/image/v2/D4E0BAQFLkmuLbRcEQg/company-logo_200_200/company-logo_200_200/0/1720637147139/policyreporter1_logo?e=2147483647&v=beta&t=2Tdn-Kb3p4cttuq-XRcV6z8zJ-H7pRtPLBtW68qY1yc"

  extra_property_mappings = [
    authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "vault_kv_secret" "policy_reporter_oidc_secret" {
  path = local.vault_secret

  # Cles attendues par l'UI Policy Reporter ("openIDConnect.secretRef") :
  # discoveryUrl, clientId, clientSecret.
  data_json = jsonencode({
    discoveryUrl = "https://auth.etsmtl.club/application/o/${local.app_slug}/.well-known/openid-configuration"
    clientId     = module.oidc.client_id
    clientSecret = module.oidc.client_secret
  })
}

resource "authentik_policy_binding" "policy_reporter_access" {
  target = module.oidc.application_uuid
  group  = authentik_group.policy_reporter_users.id
  order  = 0
}

moved {
  from = random_password.policy_reporter_client_secret
  to   = module.oidc.random_password.client_secret[0]
}

moved {
  from = authentik_provider_oauth2.policy_reporter
  to   = module.oidc.authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.policy_reporter
  to   = module.oidc.authentik_application.application
}
