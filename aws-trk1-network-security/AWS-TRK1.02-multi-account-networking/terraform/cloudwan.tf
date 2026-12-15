# LINE 2 (global version) · AWS Cloud WAN: one policy, an edge per Region, prod/dev/shared segments.
# LINE 3 · Change safely: the Dry Run policy is rendered here too (output cloudwan_dryrun_policy) for verify.sh.
# STRESS TEST · stress_mistag tags the dev VPC's attachment segment=prod: prod requires acceptance, so it waits.
# Gated by enable_cloud_wan: ~$0.50/hour per edge, and 20-30 minutes to create.

locals {
  cw = var.enable_cloud_wan ? 1 : 0

  # VPCs attached to Cloud WAN in the home Region (claims is on the Transit Gateway too)
  # STRESS TEST: with stress_mistag the dev VPC's attachment is tagged prod by mistake.
  cw_home_vpcs = var.enable_cloud_wan ? { claims = "prod", dev = var.stress_mistag ? "prod" : "dev", shared = "shared" } : {}
}

# Policy document: the whole global network in one place
data "aws_networkmanager_core_network_policy_document" "live" {
  core_network_configuration {
    vpn_ecmp_support = false
    asn_ranges       = ["64512-64555"]
    dynamic "edge_locations" {
      for_each = var.cloudwan_regions
      content { location = edge_locations.value }
    }
  }

  segments {
    name                          = "prod"
    description                   = "production: new attachments wait for a person to accept them"
    require_attachment_acceptance = true
  }
  segments {
    name                          = "dev"
    description                   = "development: never routes to prod"
    require_attachment_acceptance = false
  }
  segments {
    name                          = "shared"
    description                   = "shared services"
    require_attachment_acceptance = false
  }

  # shared services answer prod (and dev, after the change the episode Dry-Runs)
  segment_actions {
    action     = "share"
    mode       = "attachment-route"
    segment    = "shared"
    share_with = var.cloudwan_share_shared_with_dev ? ["prod", "dev"] : ["prod"]
  }

  # The attachment's "segment" tag decides its segment
  attachment_policies {
    rule_number     = 100
    condition_logic = "or"
    conditions {
      type = "tag-exists"
      key  = "segment"
    }
    action {
      association_method = "tag"
      tag_value_of_key   = "segment"
    }
  }
}

# The same policy with the one change (shared also shared with dev), for the Dry Run in verify.sh
data "aws_networkmanager_core_network_policy_document" "dryrun" {
  core_network_configuration {
    vpn_ecmp_support = false
    asn_ranges       = ["64512-64555"]
    dynamic "edge_locations" {
      for_each = var.cloudwan_regions
      content { location = edge_locations.value }
    }
  }
  segments {
    name                          = "prod"
    description                   = "production: new attachments wait for a person to accept them"
    require_attachment_acceptance = true
  }
  segments {
    name                          = "dev"
    description                   = "development: never routes to prod"
    require_attachment_acceptance = false
  }
  segments {
    name                          = "shared"
    description                   = "shared services"
    require_attachment_acceptance = false
  }
  segment_actions {
    action     = "share"
    mode       = "attachment-route"
    segment    = "shared"
    share_with = ["prod", "dev"]
  }
  attachment_policies {
    rule_number     = 100
    condition_logic = "or"
    conditions {
      type = "tag-exists"
      key  = "segment"
    }
    action {
      association_method = "tag"
      tag_value_of_key   = "segment"
    }
  }
}

resource "aws_networkmanager_global_network" "group" {
  count       = local.cw
  description = "Halcyon group global network (AWS-TRK1.02)"
  tags        = { Name = "${var.name_prefix}-global" }
}

resource "aws_networkmanager_core_network" "group" {
  count               = local.cw
  global_network_id   = aws_networkmanager_global_network.group[0].id
  description         = "Halcyon group core network"
  create_base_policy  = true
  base_policy_regions = var.cloudwan_regions
  tags                = { Name = "${var.name_prefix}-core" }
}

resource "aws_networkmanager_core_network_policy_attachment" "group" {
  count           = local.cw
  core_network_id = aws_networkmanager_core_network.group[0].id
  policy_document = data.aws_networkmanager_core_network_policy_document.live.json
}

# ---------------------------------------------------------------- home-Region attachments
resource "aws_networkmanager_vpc_attachment" "home" {
  for_each        = local.cw_home_vpcs
  core_network_id = aws_networkmanager_core_network_policy_attachment.group[0].core_network_id
  vpc_arn         = aws_vpc.this[each.key].arn
  subnet_arns     = [for i, _ in local.azs : aws_subnet.this["${each.key}-${i}"].arn]
  tags            = { Name = "${var.name_prefix}-cw-${each.key}", segment = each.value }
  # a changed segment tag means a new attachment (so the mistake shows as PENDING_ATTACHMENT_ACCEPTANCE)
  lifecycle { replace_triggered_by = [terraform_data.cw_segment[each.key]] }
}

resource "terraform_data" "cw_segment" {
  for_each = local.cw_home_vpcs
  input    = each.value
}

# prod attachments need a person (here: Terraform, on purpose) to accept them
resource "aws_networkmanager_attachment_accepter" "home_prod" {
  for_each        = { for k, v in local.cw_home_vpcs : k => v if k == "claims" } # dev is never accepted
  attachment_id   = aws_networkmanager_vpc_attachment.home[each.key].id
  attachment_type = "VPC"
}

# ---------------------------------------------------------------- the rival's second Region
data "aws_availability_zones" "west" {
  count    = local.cw
  provider = aws.west
  state    = "available"
}

resource "aws_vpc" "rival_west" {
  count                = local.cw
  provider             = aws.west
  cidr_block           = "10.47.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name_prefix}-rival-west", Owner = "rival", segment = "prod" }
}

resource "aws_subnet" "rival_west" {
  count             = var.enable_cloud_wan ? 2 : 0
  provider          = aws.west
  vpc_id            = aws_vpc.rival_west[0].id
  cidr_block        = cidrsubnet("10.47.0.0/16", 8, 10 + count.index)
  availability_zone = data.aws_availability_zones.west[0].names[count.index]
  tags              = { Name = "${var.name_prefix}-rival-west-${count.index}" }
}

resource "aws_networkmanager_vpc_attachment" "rival_west" {
  count           = local.cw
  core_network_id = aws_networkmanager_core_network_policy_attachment.group[0].core_network_id
  vpc_arn         = aws_vpc.rival_west[0].arn
  subnet_arns     = aws_subnet.rival_west[*].arn
  tags            = { Name = "${var.name_prefix}-cw-rival-west", segment = "prod" }
}

resource "aws_networkmanager_attachment_accepter" "rival_west" {
  count           = local.cw
  attachment_id   = aws_networkmanager_vpc_attachment.rival_west[0].id
  attachment_type = "VPC"
}

# claims <-> rival-west over the core network
resource "aws_route" "claims_to_west" {
  count                  = local.cw
  route_table_id         = aws_route_table.this["claims"].id
  destination_cidr_block = "10.47.0.0/16"
  core_network_arn       = aws_networkmanager_core_network.group[0].arn
  depends_on             = [aws_networkmanager_attachment_accepter.home_prod]
}

resource "aws_route_table" "rival_west" {
  count    = local.cw
  provider = aws.west
  vpc_id   = aws_vpc.rival_west[0].id
  route {
    cidr_block       = local.vpcs.claims.cidr
    core_network_arn = aws_networkmanager_core_network.group[0].arn
  }
  tags       = { Name = "${var.name_prefix}-rival-west-rt" }
  depends_on = [aws_networkmanager_attachment_accepter.rival_west]
}

resource "aws_route_table_association" "rival_west" {
  count          = var.enable_cloud_wan ? 2 : 0
  provider       = aws.west
  subnet_id      = aws_subnet.rival_west[count.index].id
  route_table_id = aws_route_table.rival_west[0].id
}

# ---------------------------------------------------------------- STRESS TEST: the wrong tag
# No extra VPC (the account's VPC quota is the limit): stress_mistag re-tags the dev VPC's attachment as prod
# (see cw_home_vpcs above). Nobody accepts it, so it waits in PENDING_ATTACHMENT_ACCEPTANCE and routes nowhere.
