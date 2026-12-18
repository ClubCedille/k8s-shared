# Groupes générés par clubs (voir locals.tf).
resource "authentik_group" "club" {
  for_each = toset(local.clubs)
  name     = "club-${each.key}"
  roles    = can(local.club_group_roles[each.key]) ? [local.club_group_roles[each.key]] : []
}

resource "authentik_group" "exec" {
  for_each = toset(local.clubs)
  name     = "exec-${each.key}"
  roles    = [authentik_rbac_role.exec[each.key].id]
}

# Groupes supplémentaires déclarés par club (voir data/authentik-extra-groups.yaml).
resource "authentik_group" "extra" {
  for_each = toset(local.authentik_extra_groups)
  name     = each.key
}

resource "authentik_group" "event_mgmt" {
  name = "pmx-event-mgmt"
}

resource "authentik_group" "proxmox-user" {
  for_each = { for c in local.proxmox : c.name => c.group }
  name     = "${each.value}-user"
}

resource "authentik_group" "proxmox-exec" {
  for_each = { for c in local.proxmox : c.name => c.group }
  name     = "${each.value}-admin"
}

# Autres groupes
resource "authentik_group" "authentik_admins" {
  name         = "authentik Admins"
  is_superuser = true
}

resource "authentik_group" "admin" {
  name         = "admin"
  is_superuser = false
}

resource "authentik_group" "authentik_agent-users" {
  name  = "authentik Agent-Users"
  roles = [authentik_rbac_role.authentik_agent-users.id]
}

resource "authentik_group" "authentik_read-only" {
  name  = "authentik Read-only"
  roles = [authentik_rbac_role.authentik_read-only.id]
}

resource "authentik_group" "gcp-editors" {
  name = "gcp-editors"
}

resource "authentik_group" "gcp-viewers" {
  name = "gcp-viewers"
}

resource "authentik_group" "grafana-dashboard-creators" {
  name = "grafana-dashboard-creators"
}

resource "authentik_group" "grafana-metrics-explorers" {
  name = "grafana-metrics-explorers"
}

resource "authentik_group" "netbox-admin" {
  name = "netbox-Admin"
}

resource "authentik_group" "netbox-editor" {
  name = "netbox-Editor"
}

resource "authentik_group" "netbox-viewer" {
  name = "netbox-Viewer"
}

resource "authentik_group" "ocisadmin" {
  name = "ocisAdmin"
}

resource "authentik_group" "ocisuser" {
  name = "ocisUser"
}

resource "authentik_group" "omni-admin" {
  name = "omni-admin"
}

resource "authentik_group" "omni-user" {
  name = "omni-user"
}

resource "authentik_group" "omni-viewer" {
  name = "omni-viewer"
}

resource "authentik_group" "summercamp" {
  name = "summercamp"
}

resource "authentik_group" "grandmaster_capitaines" {
  name = "grandmaster-capitaines"
}

resource "authentik_group" "grandmaster_capitaine_administratif" {
  name = "grandmaster-capitaine-administratif"
}

resource "authentik_group" "grandmaster_capitaine_technique" {
  name = "grandmaster-capitaine-technique"
}

resource "authentik_group" "grandmaster_gestionnaire_beton" {
  name = "grandmaster-gestionnaire-beton"
}

resource "authentik_group" "grandmaster_user" {
  name = "grandmaster-user"
}

moved {
  from = authentik_group.club["veloom"]
  to   = authentik_group.club["evovelo"]
}

moved {
  from = authentik_group.exec["veloom"]
  to   = authentik_group.exec["evovelo"]
}

moved {
  from = authentik_rbac_role.exec["veloom"]
  to   = authentik_rbac_role.exec["evovelo"]
}

moved {
  from = authentik_group.formulemaster_capitaines
  to   = authentik_group.grandmaster_capitaines
}

moved {
  from = authentik_group.formulemaster_gestionnaires_beton
  to   = authentik_group.grandmaster_gestionnaires_beton
}

moved {
  from = authentik_group.formulemaster_users
  to   = authentik_group.grandmaster_users
}

moved {
  from = authentik_group.grandmaster_gestionnaires_beton
  to   = authentik_group.grandmaster_gestionnaire_beton
}

moved {
  from = authentik_group.grandmaster_users
  to   = authentik_group.grandmaster_user
}
