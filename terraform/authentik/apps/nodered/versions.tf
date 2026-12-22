terraform {
  required_providers {
    authentik = {
      source = "goauthentik/authentik"
    }
    random = {
      source = "hashicorp/random"
    }
    vault = {
      source = "hashicorp/vault"
    }
  }
}
