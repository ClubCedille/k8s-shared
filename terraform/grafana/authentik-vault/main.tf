terraform {
  required_version = ">=1.14"
  backend "kubernetes" {
    secret_suffix = "state-grafana"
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
  app_slug = "grafana"
  app_name = "Grafana"
  hostname = "grafana.etsmtl.club"
  # secret-reader's Vault policy scopes reads to kv/data/<namespace>/
  # <service_account_name>/* -- Grafana runs in namespace "monitoring"
  # (not "grafana") with serviceAccount: default (confirmed live: 403
  # permission denied with the wrong namespace segment).
  vault_secret = "kv/data/monitoring/default/grafana-oidc-secret"
}

# Membership in either group grants the Grafana "Editor" role (dashboard
# creation + Explore/Drilldown) on next login, via role_attribute_path in
# apps/grafana/helm/values.yaml. Kept as two separate groups rather than
# one, even though they currently grant the same Grafana role -- Grafana
# OSS has no Team Sync (Enterprise-only, confirmed against Grafana's own
# docs), so a finer-grained "Explore only, no dashboard editing" tier
# isn't achievable without either paying for Enterprise or standing up a
# custom sync job; splitting the groups now means membership is already
# tracked separately if/when one of those becomes worth doing.
resource "authentik_group" "grafana_dashboard_creators" {
  name = "grafana-dashboard-creators"
}

resource "authentik_group" "grafana_metrics_explorers" {
  name = "grafana-metrics-explorers"
}

# Ces trois groupes ne donnent pas un rôle dans l'org par défaut (Cedille)
# mais l'accès à l'org séparée "Lan_ETS" : org_mapping dans
# apps/grafana/helm/values.yaml les mappe vers Admin/Editor/Viewer dans
# cette org au prochain login OIDC. Les groupes ci-dessus restent les
# seuls à élever le rôle dans Cedille.
resource "authentik_group" "grafana_lanets_admin" {
  name = "grafana-lanets-admin"
}

resource "authentik_group" "grafana_lanets_editor" {
  name = "grafana-lanets-editor"
}

resource "authentik_group" "grafana_lanets_viewer" {
  name = "grafana-lanets-viewer"
}

# None of the existing apps expose the "groups" claim except Coder's own
# provider-specific mapping (terraform/coder/authentik-vault) -- property
# mappings are attached per-provider in Authentik, so Grafana needs its
# own copy of the same expression rather than reusing Coder's.
resource "authentik_property_mapping_provider_scope" "groups" {
  name       = "grafana-scope-groups"
  scope_name = "groups"
  expression = "return {\"groups\": [group.name for group in user.ak_groups.all()]}"
}

module "oidc" {
  source = "../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/login/generic_oauth"

  grant_types   = ["authorization_code", "refresh_token"]
  email_mapping = "verified"
  meta_icon     = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/grafana.png"

  extra_property_mappings = [
    authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "vault_kv_secret" "grafana_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

moved {
  from = random_password.grafana_client_secret
  to   = module.oidc.random_password.client_secret[0]
}

moved {
  from = authentik_provider_oauth2.grafana
  to   = module.oidc.authentik_provider_oauth2.provider
}

moved {
  from = authentik_application.grafana
  to   = module.oidc.authentik_application.application
}
