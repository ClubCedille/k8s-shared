# Generic Authentik OIDC application + provider, backed by a random client
# secret. The calling stack keeps ownership of its Vault secret so it can add
# app-specific keys alongside the OIDC credentials.

terraform {
  required_version = ">= 1.14"

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = ">= 2026.5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = ">= 3.8.1"
    }
  }
}

resource "random_password" "client_secret" {
  count = var.create_client_secret ? 1 : 0

  length           = 48
  special          = true
  override_special = "!-_="
}

data "authentik_flow" "default_authorization_flow" {
  slug = "default-provider-authorization-explicit-consent"
}

data "authentik_flow" "default_invalidation_flow" {
  slug = "default-provider-invalidation-flow"
}

data "authentik_property_mapping_provider_scope" "openid" {
  managed = "goauthentik.io/providers/oauth2/scope-openid"
}

data "authentik_property_mapping_provider_scope" "email_managed" {
  count = var.email_mapping == "managed" ? 1 : 0

  managed = "goauthentik.io/providers/oauth2/scope-email"
}

data "authentik_property_mapping_provider_scope" "email_verified" {
  count = var.email_mapping == "verified" ? 1 : 0

  name = "cedille-scope-email-verified"
}

data "authentik_property_mapping_provider_scope" "profile" {
  managed = "goauthentik.io/providers/oauth2/scope-profile"
}

data "authentik_certificate_key_pair" "default" {
  name = "authentik Self-signed Certificate"
}

locals {
  email_mapping_id = (
    var.email_mapping == "managed"
    ? data.authentik_property_mapping_provider_scope.email_managed[0].id
    : data.authentik_property_mapping_provider_scope.email_verified[0].id
  )

  client_secret = (
    var.create_client_secret
    ? random_password.client_secret[0].result
    : null
  )

  property_mappings = concat(
    [
      data.authentik_property_mapping_provider_scope.openid.id,
      local.email_mapping_id,
      data.authentik_property_mapping_provider_scope.profile.id,
    ],
    var.extra_property_mappings,
  )
}

resource "authentik_provider_oauth2" "provider" {
  name          = var.app_slug
  client_id     = var.app_slug
  client_secret = local.client_secret
  client_type   = var.client_type
  grant_types   = var.grant_types

  authorization_flow = data.authentik_flow.default_authorization_flow.id
  invalidation_flow  = data.authentik_flow.default_invalidation_flow.id
  signing_key        = var.signing_key ? data.authentik_certificate_key_pair.default.id : null

  access_token_validity  = var.access_token_validity
  refresh_token_validity = var.refresh_token_validity

  property_mappings = local.property_mappings

  allowed_redirect_uris = [
    {
      matching_mode     = "strict"
      redirect_uri_type = "authorization"
      url               = var.redirect_uri
    },
  ]
}

resource "authentik_application" "application" {
  name              = var.app_name
  slug              = var.app_slug
  protocol_provider = authentik_provider_oauth2.provider.id
  meta_icon         = var.meta_icon
  meta_launch_url   = var.meta_launch_url
  open_in_new_tab   = var.open_in_new_tab

  # The portal folder is managed manually in Authentik.
  lifecycle {
    ignore_changes = [group]
  }
}
