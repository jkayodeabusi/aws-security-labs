# AWS-TRK1.04 · Scaling an AWS AI App for a 40x Traffic Surge
# HailWatch (fictional insurtech): Region A us-east-1 (10.80.0.0/16) and Region B us-west-2 (10.81.0.0/16).
data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}

resource "random_id" "suffix" { byte_length = 3 }

resource "random_password" "key" {
  for_each = var.insurers
  length   = 32
  special  = false
}

locals {
  name    = "hailwatch-trk104"
  account = data.aws_caller_identity.me.account_id
  suffix  = random_id.suffix.hex
  keys    = { for k, _ in var.insurers : k => random_password.key[k].result }
}

data "archive_file" "app" {
  type        = "zip"
  source_file = "${path.module}/../app/app.py"
  output_path = "${path.module}/.build/app.zip"
}

data "archive_file" "analyze" {
  type        = "zip"
  source_dir  = "${path.module}/../app/analyze"
  output_path = "${path.module}/.build/analyze.zip"
}

# ---------------------------------------------------------------- the token ledger (global table when Region B is on)
resource "aws_dynamodb_table" "ledger" {
  name             = "${local.name}-ledger"
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "pk"
  stream_enabled   = var.enable_second_region
  stream_view_type = var.enable_second_region ? "NEW_AND_OLD_IMAGES" : null

  attribute {
    name = "pk"
    type = "S"
  }

  dynamic "replica" {
    for_each = var.enable_second_region ? ["us-west-2"] : []
    content { region_name = replica.value }
  }
}

resource "aws_dynamodb_table_item" "allowance" {
  for_each   = var.insurers
  table_name = aws_dynamodb_table.ledger.name
  hash_key   = "pk"
  item = jsonencode({
    pk        = { S = "insurer#${each.key}" }
    allowance = { N = tostring(each.value) }
    remaining = { N = tostring(each.value) }
  })
  lifecycle { ignore_changes = [item] } # the API spends it; re-seed with: terraform apply -replace=...
}

module "region_a" {
  source       = "./modules/region"
  name         = "${local.name}-a"
  cidr         = "10.80.0.0/16"
  unhealthy    = var.fail_region_a
  slow_ms      = var.slow_backend_ms
  app_zip      = data.archive_file.app.output_path
  app_hash     = data.archive_file.app.output_base64sha256
  analyze_zip  = data.archive_file.analyze.output_path
  analyze_hash = data.archive_file.analyze.output_base64sha256
  ledger_table = aws_dynamodb_table.ledger.name
  insurers     = keys(var.insurers)
  insurer_keys = local.keys
  model_id     = var.model_id
}

module "region_b" {
  count        = var.enable_second_region ? 1 : 0
  source       = "./modules/region"
  providers    = { aws = aws.west }
  name         = "${local.name}-b"
  cidr         = "10.81.0.0/16"
  nlb_eips     = var.enable_network_monitor
  app_zip      = data.archive_file.app.output_path
  app_hash     = data.archive_file.app.output_base64sha256
  analyze_zip  = data.archive_file.analyze.output_path
  analyze_hash = data.archive_file.analyze.output_base64sha256
  ledger_table = aws_dynamodb_table.ledger.name
  insurers     = keys(var.insurers)
  insurer_keys = local.keys
  model_id     = var.model_id
  depends_on   = [aws_dynamodb_table.ledger]
}
