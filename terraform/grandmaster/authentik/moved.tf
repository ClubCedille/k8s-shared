moved {
  from = authentik_provider_proxy.formulemaster
  to   = authentik_provider_proxy.grandmaster
}

moved {
  from = authentik_application.formulemaster
  to   = authentik_application.grandmaster
}

moved {
  from = authentik_policy_binding.formulemaster["formulemaster-gestionnaires-beton"]
  to   = authentik_policy_binding.grandmaster["grandmaster-gestionnaires-beton"]
}

moved {
  from = authentik_policy_binding.formulemaster["formulemaster-users"]
  to   = authentik_policy_binding.grandmaster["grandmaster-users"]
}

moved {
  from = authentik_outpost_provider_attachment.formulemaster
  to   = authentik_outpost_provider_attachment.grandmaster
}

moved {
  from = authentik_policy_binding.grandmaster["grandmaster-gestionnaires-beton"]
  to   = authentik_policy_binding.grandmaster["grandmaster-gestionnaire-beton"]
}

moved {
  from = authentik_policy_binding.grandmaster["grandmaster-users"]
  to   = authentik_policy_binding.grandmaster["grandmaster-user"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-conception"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-conception"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-conception"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-conception"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-fabrication"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-fabrication"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-fabrication"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-fabrication"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-esthetique"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-esthetique"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-esthetique"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-esthetique"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-controle-qualite"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-controle-qualite"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-controle-qualite"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-controle-qualite"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-pagayage"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-pagayage"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-pagayage"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-pagayage"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-academique"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-academique"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-academique"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-academique"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-tresorerie"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-tresorerie"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-tresorerie"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-tresorerie"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-evenementiel"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-evenementiel"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-evenementiel"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-evenementiel"]
}

moved {
  from = authentik_group.grandmaster_sphere["grandmaster-gestionnaires-multimedia"]
  to   = authentik_group.grandmaster_sphere["grandmaster-gestionnaire-multimedia"]
}

moved {
  from = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaires-multimedia"]
  to   = authentik_policy_binding.grandmaster_sphere["grandmaster-gestionnaire-multimedia"]
}
