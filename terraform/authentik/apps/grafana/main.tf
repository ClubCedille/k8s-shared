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

# Les groupes grafana-dashboard-creators et grafana-metrics-explorers sont
# gérés par le root central (groups.tf). Ces trois groupes ne donnent pas un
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

# Claim `groups` partage, gere par le root central terraform/authentik.
data "authentik_property_mapping_provider_scope" "groups" {
  name = "cedille-scope-groups"
}

module "oidc" {
  source = "../../../modules/authentik-oidc-app"

  app_slug     = local.app_slug
  app_name     = local.app_name
  redirect_uri = "https://${local.hostname}/login/generic_oauth"

  grant_types   = ["authorization_code", "refresh_token"]
  email_mapping = "verified"
  meta_icon     = "https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png/grafana.png"

  extra_property_mappings = [
    data.authentik_property_mapping_provider_scope.groups.id,
  ]
}

resource "vault_kv_secret" "grafana_oidc_secret" {
  path = local.vault_secret

  data_json = jsonencode({
    OIDC_CLIENT_ID     = module.oidc.client_id
    OIDC_CLIENT_SECRET = module.oidc.client_secret
  })
}

