locals {
  hostname      = "vyos.mirror.etsmtl.club"
  internal_host = "http://vyos-mirror-frontend.vyos-mirror.svc.cluster.local:80"
}

data "authentik_flow" "vyos_mirror_authorization" {
  slug = "default-provider-authorization-implicit-consent"
}

data "authentik_flow" "vyos_mirror_invalidation" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_outpost" "vyos_mirror_embedded" {
  name = "authentik Embedded Outpost"
}

resource "authentik_provider_proxy" "vyos_mirror" {
  name                  = "VyOS Mirror"
  mode                  = "proxy"
  external_host         = "https://${local.hostname}"
  internal_host         = local.internal_host
  authorization_flow    = data.authentik_flow.vyos_mirror_authorization.id
  invalidation_flow     = data.authentik_flow.vyos_mirror_invalidation.id
  intercept_header_auth = false
}

resource "authentik_application" "vyos_mirror" {
  name               = "VyOS Mirror"
  slug               = "vyos-mirror"
  protocol_provider  = authentik_provider_proxy.vyos_mirror.id
  policy_engine_mode = "any"
}

resource "authentik_outpost_provider_attachment" "vyos_mirror" {
  outpost           = data.authentik_outpost.vyos_mirror_embedded.id
  protocol_provider = authentik_provider_proxy.vyos_mirror.id
}
