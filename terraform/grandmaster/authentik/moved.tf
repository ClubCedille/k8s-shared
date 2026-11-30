moved {
  from = authentik_provider_proxy.formulemaster
  to   = authentik_provider_proxy.grandmaster
}

moved {
  from = authentik_application.formulemaster
  to   = authentik_application.grandmaster
}

moved {
  from = authentik_policy_binding.formulemaster["formulemaster-capitaines"]
  to   = authentik_policy_binding.grandmaster["grandmaster-capitaines"]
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
