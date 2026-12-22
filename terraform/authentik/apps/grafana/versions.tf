terraform {
  required_version = ">= 1.14"

  required_providers {
    authentik = {
      source  = "goauthentik/authentik"
      version = ">= 2026.5.0"
    }
    vault = {
      source  = "hashicorp/vault"
      version = ">= 5.9.0"
    }
  }
}
