# ---- Cost gate: enable_aurora_global. A relational database with a copy in the other Region.
locals {
  aurora  = var.enable_aurora_global ? 1 : 0
  engine  = "aurora-postgresql"
  version = "17.12"
}

resource "random_password" "db" {
  count   = local.aurora
  length  = 30
  special = false
}

resource "aws_secretsmanager_secret" "db" {
  count                   = local.aurora
  name_prefix             = "${local.name}-db-"
  recovery_window_in_days = 0
  replica { region = var.standby }
}

resource "aws_secretsmanager_secret_version" "db" {
  count         = local.aurora
  secret_id     = aws_secretsmanager_secret.db[0].id
  secret_string = jsonencode({ username = "claims", password = random_password.db[0].result })
}

resource "aws_rds_global_cluster" "this" {
  count                     = local.aurora
  global_cluster_identifier = local.name
  engine                    = local.engine
  engine_version            = local.version
  database_name             = "claims"
  storage_encrypted         = true
}

resource "aws_db_subnet_group" "this" {
  for_each   = local.aurora == 1 ? local.regions : {}
  region     = each.key
  name       = "${local.name}-db"
  subnet_ids = each.value.subnets
}

resource "aws_security_group" "db" {
  for_each    = local.aurora == 1 ? local.regions : {}
  region      = each.key
  name        = "${local.name}-db"
  description = "No way in from the network. The lab uses the Data API."
  vpc_id      = each.value.vpc
}

data "aws_kms_alias" "rds" {
  region = var.standby
  name   = "alias/aws/rds"
}

resource "aws_rds_cluster" "main" {
  count                     = local.aurora
  region                    = var.primary
  cluster_identifier        = "${local.name}-main"
  global_cluster_identifier = aws_rds_global_cluster.this[0].id
  engine                    = local.engine
  engine_version            = local.version
  database_name             = "claims"
  master_username           = "claims"
  master_password           = random_password.db[0].result
  db_subnet_group_name      = aws_db_subnet_group.this[var.primary].name
  vpc_security_group_ids    = [aws_security_group.db[var.primary].id]
  storage_encrypted         = true
  enable_http_endpoint      = true
  skip_final_snapshot       = true
  serverlessv2_scaling_configuration {
    min_capacity = 0.5
    max_capacity = 2
  }
  lifecycle { ignore_changes = [global_cluster_identifier, replication_source_identifier] }
}

resource "aws_rds_cluster_instance" "main" {
  count               = local.aurora
  region              = var.primary
  identifier          = "${local.name}-main-1"
  cluster_identifier  = aws_rds_cluster.main[0].id
  engine              = local.engine
  engine_version      = local.version
  instance_class      = "db.serverless"
  publicly_accessible = false
}

resource "aws_rds_cluster" "standby" {
  count                     = local.aurora
  region                    = var.standby
  cluster_identifier        = "${local.name}-standby"
  global_cluster_identifier = aws_rds_global_cluster.this[0].id
  engine                    = local.engine
  engine_version            = local.version
  db_subnet_group_name      = aws_db_subnet_group.this[var.standby].name
  vpc_security_group_ids    = [aws_security_group.db[var.standby].id]
  storage_encrypted         = true
  kms_key_id                = data.aws_kms_alias.rds.target_key_arn
  enable_http_endpoint      = true
  skip_final_snapshot       = true
  serverlessv2_scaling_configuration {
    min_capacity = 0.5
    max_capacity = 2
  }
  lifecycle { ignore_changes = [global_cluster_identifier, replication_source_identifier] }
  depends_on = [aws_rds_cluster_instance.main]
}

resource "aws_rds_cluster_instance" "standby" {
  count               = local.aurora
  region              = var.standby
  identifier          = "${local.name}-standby-1"
  cluster_identifier  = aws_rds_cluster.standby[0].id
  engine              = local.engine
  engine_version      = local.version
  instance_class      = "db.serverless"
  publicly_accessible = false
}
