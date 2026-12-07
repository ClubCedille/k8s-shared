# Terraform dependency-track -- provisionne :
#   1. l'application OIDC Authentik (SSO de l'UI Dependency-Track) ;
#   2. les secrets Vault lus par les VaultStaticSecret de apps/dependency-track.
#
# A appliquer AVANT le premier sync ArgoCD de l'app, sinon les secrets
# Kubernetes n'existent pas et les pods restent en attente.
terraform {
  required_version = ">=1.14"
  backend "kubernetes" {
    secret_suffix = "state-dependency-track"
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
  app_slug   = "dependency-track"
  app_name   = "Dependency Track"
  namespace  = "dependency-track"
  hostname   = "dependency-track.etsmtl.club"
  issuer     = "https://auth.etsmtl.club/application/o/dependency-track/"
  vault_base = "kv/data/${local.namespace}/default"
}

#-------------------------------------------------------------------------------
# Secrets consommes par les VaultStaticSecret (role `secret-reader`, scope
# kv/data/<namespace>/<sa>/*).
#-------------------------------------------------------------------------------

resource "random_password" "db_password" {
  length  = 32
  special = false
}

resource "random_password" "kek" {
  # 32 octets aleatoires, puis base64 : format attendu par
  # secretManagement.database.kek.mode=config de Dependency-Track.
  length  = 32
  special = false
}

resource "vault_kv_secret" "db_secret" {
  path = "${local.vault_base}/dependency-track-db-secret"

  # Cles username/password : memes cles pour CNPG (basic-auth) et pour
  # database.existingSecret du chart Helm. owner du schema = dtrack (DDL).
  data_json = jsonencode({
    username = "dtrack"
    password = random_password.db_password.result
  })
}

resource "vault_kv_secret" "kek_secret" {
  path = "${local.vault_base}/dependency-track-kek"

  data_json = jsonencode({
    kek = base64encode(random_password.kek.result)
  })
}

resource "vault_kv_secret" "oidc_secret" {
  path = "${local.vault_base}/dependency-track-oidc-secret"

  # Le frontend Dependency-Track est un SPA public (code flow + PKCE) : il
  # n'envoie que client_id au token endpoint. Aucun clientSecret n'est requis
  # ni utilise ; le secret Vault ne contient donc que l'issuer et le clientId.
  data_json = jsonencode({
    issuer   = local.issuer
    clientId = module.oidc.client_id
  })
}

#-------------------------------------------------------------------------------
# SSO Authentik -- client public (PKCE), provisioning des utilisateurs et
# synchronisation des equipes via le claim `groups`.
#-------------------------------------------------------------------------------

resource "authentik_group" "dependency_track_users" {
  name = "dependency-track-users"
}

# Dependency-Track lit le claim `groups` pour creer les equipes (team sync).
resource "authentik_property_mapping_provider_scope" "groups" {
  name       = "dependency-track-scope-groups"
  scope_name = "groups"
  expression = "return {\"groups\": [group.name for group in user.ak_groups.all()]}"
}

module "oidc" {
  source = "../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/static/oidc-callback.html"

  # SPA : client public, authentification par PKCE uniquement. Avec le defaut
  # `confidential` et un client_secret, le token endpoint renvoie 400
  # (auth_via=unauthenticated) car le frontend n'envoie pas de secret.
  client_type          = "public"
  create_client_secret = false

  grant_types            = ["authorization_code", "refresh_token"]
  signing_key            = true
  email_mapping          = "verified"
  access_token_validity  = "hours=12"
  refresh_token_validity = "days=30"
  meta_icon              = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/dependency-track.png"

  extra_property_mappings = [
    authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "authentik_policy_binding" "dependency_track_access" {
  target = module.oidc.application_uuid
  group  = authentik_group.dependency_track_users.id
  order  = 0
}

moved {
  from = authentik_provider_oauth2.dependency_track
  to   = module.oidc.authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.dependency_track
  to   = module.oidc.authentik_application.application
}
