# One VPC per stand-in "account". All private: no internet gateway, no NAT (except the Flow Monitor option).

resource "aws_vpc" "this" {
  for_each             = local.vpcs
  cidr_block           = each.value.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # VPC Lattice service names resolve inside associated VPCs
  tags = {
    Name    = "${var.name_prefix}-${each.key}"
    Owner   = each.value.owner
    segment = each.value.segment # the tag Cloud WAN's attachment policy reads
  }
}

resource "aws_subnet" "this" {
  for_each          = local.subnets
  vpc_id            = aws_vpc.this[each.value.vpc].id
  cidr_block        = each.value.cidr
  availability_zone = each.value.az
  tags              = { Name = "${var.name_prefix}-${each.key}" }
}

resource "aws_route_table" "this" {
  for_each = local.vpcs
  vpc_id   = aws_vpc.this[each.key].id
  tags     = { Name = "${var.name_prefix}-${each.key}-rt" }
}

resource "aws_route_table_association" "this" {
  for_each       = local.subnets
  subnet_id      = aws_subnet.this[each.key].id
  route_table_id = aws_route_table.this[each.value.vpc].id
}

# Group traffic -> Transit Gateway. Whether it gets anywhere is decided by the TGW route tables (segments).
resource "aws_route" "to_tgw" {
  for_each               = local.tgw_vpcs
  route_table_id         = aws_route_table.this[each.key].id
  destination_cidr_block = local.group_supernet
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.this]
}
