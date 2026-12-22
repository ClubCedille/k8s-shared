module "app_outline" {
  source = "./apps/outline"

  db_user     = var.db_user
  db_password = var.db_password
}
