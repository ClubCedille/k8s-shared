data "authentik_user" "formulemaster_nqlp" {
  username = "quang-long-paul.nguyen.1"
}

# Ajoute uniquement ce membre. Les retraits restent gérés dans Authentik.
resource "terraform_data" "formulemaster_nqlp_membership" {
  triggers_replace = {
    group_id = data.authentik_group.formulemaster["formulemaster-users"].id
    user_id  = data.authentik_user.formulemaster_nqlp.id
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      curl --silent --show-error --fail --output /dev/null --retry 2 --max-time 30 \
        --header "Authorization: Bearer $AUTHENTIK_API_TOKEN" \
        --json "$MEMBERSHIP_REQUEST" "$MEMBERSHIP_URL"
    EOT
    environment = {
      AUTHENTIK_API_TOKEN = var.AUTHENTIK_API_TOKEN
      MEMBERSHIP_REQUEST  = jsonencode({ pk = tonumber(self.triggers_replace.user_id) })
      MEMBERSHIP_URL      = "${local.authentik_url}/api/v3/core/groups/${self.triggers_replace.group_id}/add_user/"
    }
  }
}
