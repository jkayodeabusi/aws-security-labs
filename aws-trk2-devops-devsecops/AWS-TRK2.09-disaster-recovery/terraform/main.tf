terraform {
  required_version = ">= 1.9"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = var.primary
  default_tags { tags = { Project = "halcyon-mutual", Episode = "AWS-TRK2.09", ManagedBy = "terraform" } }
}

locals {
  name    = "halcyon-trk209"
  account = data.aws_caller_identity.me.account_id
  regions = { (var.primary) = module.primary, (var.standby) = module.standby }
}

data "aws_caller_identity" "me" {}

# ---- The same service twice: full size at home, one server at the other end of the country (warm standby)
module "primary" {
  source       = "./region"
  name         = "${local.name}-main"
  region       = var.primary
  cidr         = "10.72.0.0/16"
  servers      = 3
  table        = aws_dynamodb_table.claims.name
  profile      = aws_iam_instance_profile.app.name
  allowed_cidr = var.allowed_cidr
}

module "standby" {
  source       = "./region"
  name         = "${local.name}-standby"
  region       = var.standby
  cidr         = "10.73.0.0/16"
  servers      = 1
  table        = aws_dynamodb_table.claims.name
  profile      = aws_iam_instance_profile.app.name
  allowed_cidr = var.allowed_cidr
}

# ---- The data: a global table. Every claim is copied to the other Region, usually within a second.
resource "aws_dynamodb_table" "claims" {
  name             = local.name
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "id"
  stream_enabled   = true
  stream_view_type = "NEW_AND_OLD_IMAGES"
  attribute {
    name = "id"
    type = "S"
  }
  point_in_time_recovery { enabled = true } # a copy doesn't help against a wrong delete. This does.
  replica {
    region_name            = var.standby
    point_in_time_recovery = true
  }
}

resource "aws_iam_role" "app" {
  name               = "${local.name}-app"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }] })
}

resource "aws_iam_role_policy" "app" {
  name = "claims-and-models"
  role = aws_iam_role.app.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:PutItem"], Resource = [for r in [var.primary, var.standby] : "arn:aws:dynamodb:${r}:${local.account}:table/${local.name}"] },
    { Effect = "Allow", Action = "bedrock:InvokeModel", Resource = ["arn:aws:bedrock:*::foundation-model/amazon.nova-*", "arn:aws:bedrock:*:${local.account}:inference-profile/us.amazon.nova-*"] },
  ] })
}

resource "aws_iam_instance_profile" "app" {
  name = "${local.name}-app"
  role = aws_iam_role.app.name
}

# ---- The address customers use. A made-up name: only this zone's own name servers know it.
resource "aws_route53_zone" "claims" {
  name          = var.domain
  comment       = "TRK2.09 lab"
  force_destroy = true
}

resource "aws_route53_record" "claims" {
  for_each        = local.regions
  zone_id         = aws_route53_zone.claims.zone_id
  name            = "claims.${var.domain}"
  type            = "A"
  set_identifier  = each.key
  health_check_id = one([for h in data.aws_arcregionswitch_route53_health_checks.plan.health_checks : h.health_check_id if h.region == each.key])
  failover_routing_policy { type = each.key == var.primary ? "PRIMARY" : "SECONDARY" }
  alias {
    name                   = each.value.lb_dns
    zone_id                = each.value.lb_zone
    evaluate_target_health = false # the plan decides, not a guess
  }
}
