terraform {
  required_version = ">=1.14"

  backend "kubernetes" {
    secret_suffix = "state-vyos-mirror-authentik"
    namespace     = "terraform"
    config_path   = "~/.kube/config"
  }

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = "2026.5.0"
    }
  }
}

variable "AUTHENTIK_API_TOKEN" {
  type      = string
  sensitive = true
}

provider "authentik" {
  url   = "https://auth.etsmtl.club"
  token = var.AUTHENTIK_API_TOKEN
}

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
  external_host         = "https://vyos.mirror.etsmtl.club"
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
