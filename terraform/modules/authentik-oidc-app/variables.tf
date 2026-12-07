variable "app_slug" {
  description = "Authentik application slug and OAuth2 client_id."
  type        = string
}

variable "app_name" {
  description = "Human-readable Authentik application name."
  type        = string
}

variable "redirect_uri" {
  description = "OAuth2 authorization callback URL."
  type        = string
}

variable "grant_types" {
  description = "OAuth2 grant types enabled on the provider."
  type        = list(string)
  default     = ["authorization_code"]
}

variable "client_type" {
  description = "OAuth2 client type: confidential or public."
  type        = string
  default     = "confidential"

  validation {
    condition     = contains(["confidential", "public"], var.client_type)
    error_message = "client_type must be 'confidential' or 'public'."
  }
}

variable "create_client_secret" {
  description = "Generate a client secret. Set false for public/PKCE clients."
  type        = bool
  default     = true
}

variable "signing_key" {
  description = "Sign id_tokens with the Authentik self-signed certificate (RS256)."
  type        = bool
  default     = false
}

variable "access_token_validity" {
  description = "Optional access token validity, e.g. \"hours=12\"."
  type        = string
  default     = null
}

variable "refresh_token_validity" {
  description = "Optional refresh token validity, e.g. \"days=30\"."
  type        = string
  default     = null
}

variable "email_mapping" {
  description = "Email scope mapping: managed (scope-email) or verified (cedille-scope-email-verified)."
  type        = string
  default     = "managed"

  validation {
    condition     = contains(["managed", "verified"], var.email_mapping)
    error_message = "email_mapping must be 'managed' or 'verified'."
  }
}

variable "extra_property_mappings" {
  description = "Additional Authentik property mapping IDs appended after openid/email/profile."
  type        = list(string)
  default     = []
}

variable "meta_icon" {
  description = "Optional Authentik application icon URL."
  type        = string
  default     = null
}

variable "meta_launch_url" {
  description = "Optional Authentik application launch URL."
  type        = string
  default     = null
}

variable "open_in_new_tab" {
  description = "Open the Authentik application launch URL in a new tab."
  type        = bool
  default     = false
}
