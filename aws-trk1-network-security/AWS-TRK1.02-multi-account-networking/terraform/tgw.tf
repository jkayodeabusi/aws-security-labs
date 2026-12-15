# LINE 1 · One backbone: a Transit Gateway shared with Resource Access Manager.
# LINE 2 (Transit Gateway version) · Dev never reaches prod: separate route tables per segment.

resource "aws_ec2_transit_gateway" "hub" {
  description                     = "Halcyon group backbone (AWS-TRK1.02)"
  amazon_side_asn                 = 64600
  auto_accept_shared_attachments  = "disable" # nothing joins from another account without a check
  default_route_table_association = "disable" # every attachment is placed in a segment on purpose
  default_route_table_propagation = "disable"
  dns_support                     = "enable"
  tags                            = { Name = "${var.name_prefix}-tgw" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "this" {
  for_each                                        = local.tgw_vpcs
  transit_gateway_id                              = aws_ec2_transit_gateway.hub.id
  vpc_id                                          = aws_vpc.this[each.key].id
  subnet_ids                                      = [for i, _ in local.azs : aws_subnet.this["${each.key}-${i}"].id]
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  tags                                            = { Name = "${var.name_prefix}-${each.key}-att", segment = each.value.segment }
}

# Route tables = segments
resource "aws_ec2_transit_gateway_route_table" "seg" {
  for_each           = toset(["prod", "dev", "shared"])
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
  tags               = { Name = "${var.name_prefix}-rt-${each.key}" }
}

resource "aws_ec2_transit_gateway_route_table_association" "this" {
  for_each                       = local.tgw_vpcs
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this[each.key].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.seg[each.value.segment].id
}

locals {
  # Which attachments advertise their range into which segment's route table.
  #   prod   learns prod + shared        (never dev)
  #   dev    learns dev + shared         (never prod)
  #   shared learns everyone             (shared services answer both)
  propagations = {
    "prod-claims"         = { rt = "prod", vpc = "claims" }
    "prod-rival_quotes"   = { rt = "prod", vpc = "rival_quotes" }
    "prod-shared"         = { rt = "prod", vpc = "shared" }
    "dev-dev"             = { rt = "dev", vpc = "dev" }
    "dev-shared"          = { rt = "dev", vpc = "shared" }
    "shared-claims"       = { rt = "shared", vpc = "claims" }
    "shared-rival_quotes" = { rt = "shared", vpc = "rival_quotes" }
    "shared-dev"          = { rt = "shared", vpc = "dev" }
  }
}

resource "aws_ec2_transit_gateway_route_table_propagation" "this" {
  for_each                       = local.propagations
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.this[each.value.vpc].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.seg[each.value.rt].id
}

# BREAK IT: the day-one black hole. A static route beats a propagated route for the same prefix, so this
# blackhole wins and the claims app's traffic to the rival's quotes service is dropped at the gateway.
resource "aws_ec2_transit_gateway_route" "blackhole" {
  count                          = var.break_blackhole ? 1 : 0
  destination_cidr_block         = local.vpcs.rival_quotes.cidr
  blackhole                      = true
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.seg["prod"].id
}

# ---------------------------------------------------------------- RAM: share the hub with the group
resource "aws_ram_resource_share" "tgw" {
  name                      = "${var.name_prefix}-tgw-share"
  allow_external_principals = var.ram_allow_external_principals
}

resource "aws_ram_resource_association" "tgw" {
  resource_arn       = aws_ec2_transit_gateway.hub.arn
  resource_share_arn = aws_ram_resource_share.tgw.arn
}

resource "aws_ram_principal_association" "tgw" {
  count              = var.share_principal == "" ? 0 : 1
  principal          = var.share_principal
  resource_share_arn = aws_ram_resource_share.tgw.arn
}
