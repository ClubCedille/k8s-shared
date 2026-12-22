module "app_inventree" {
  source = "./apps/inventree"

  inventree_admin_email = var.INVENTREE_ADMIN_EMAIL
}
