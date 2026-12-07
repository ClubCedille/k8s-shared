output "client_id" {
  description = "OAuth2 client_id."
  value       = authentik_provider_oauth2.provider.client_id
}

output "client_secret" {
  description = "OAuth2 client_secret (null for public clients)."
  value       = local.client_secret
  sensitive   = true
}

output "provider_id" {
  description = "Authentik OAuth2 provider ID."
  value       = authentik_provider_oauth2.provider.id
}

output "application_id" {
  description = "Authentik application ID."
  value       = authentik_application.application.id
}

output "application_uuid" {
  description = "Authentik application UUID, used by policy bindings."
  value       = authentik_application.application.uuid
}
