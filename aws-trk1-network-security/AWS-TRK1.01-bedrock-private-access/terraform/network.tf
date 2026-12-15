# ---------------------------------------------------------------------------
# The VPC: dual-stack, addressed from IPAM, and with no way to reach the internet.
# ---------------------------------------------------------------------------
resource "aws_vpc" "halcyon" {
  cidr_block          = var.enable_ipam ? null : var.vpc_cidr
  ipv4_ipam_pool_id   = var.enable_ipam ? aws_vpc_ipam_pool.private[0].id : null
  ipv4_netmask_length = var.enable_ipam ? 16 : null

  assign_generated_ipv6_cidr_block = true
  enable_dns_support               = true # required for private DNS on interface endpoints
  enable_dns_hostnames             = true

  tags       = { Name = "${local.name}-claims-vpc" }
  depends_on = [aws_vpc_ipam_pool_cidr.private]
}

# App tier: the claims assistant (Lambda ENIs), probe ENI, optional EC2 worker.
resource "aws_subnet" "app" {
  count             = var.az_count
  vpc_id            = aws_vpc.halcyon.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(local.vpc_cidr, 8, count.index)
  ipv6_cidr_block   = cidrsubnet(aws_vpc.halcyon.ipv6_cidr_block, 8, count.index)
  tags              = { Name = "${local.name}-app-${local.azs[count.index]}", Tier = "app" }
}

# Endpoint tier: interface endpoint ENIs live here, on their own trust boundary.
resource "aws_subnet" "endpoints" {
  count             = var.az_count
  vpc_id            = aws_vpc.halcyon.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(local.vpc_cidr, 8, 10 + count.index)
  ipv6_cidr_block   = cidrsubnet(aws_vpc.halcyon.ipv6_cidr_block, 8, 10 + count.index)
  tags              = { Name = "${local.name}-endpoints-${local.azs[count.index]}", Tier = "endpoints" }
}

# ---------- route tables: note what is NOT here: no 0.0.0.0/0, no ::/0 ----------
resource "aws_route_table" "app" {
  vpc_id = aws_vpc.halcyon.id
  tags   = { Name = "${local.name}-app-rt" }
}

resource "aws_route_table_association" "app" {
  count          = var.az_count
  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.app.id
}

resource "aws_route_table" "endpoints" {
  vpc_id = aws_vpc.halcyon.id
  tags   = { Name = "${local.name}-endpoints-rt" }
}

resource "aws_route_table_association" "endpoints" {
  count          = var.az_count
  subnet_id      = aws_subnet.endpoints[count.index].id
  route_table_id = aws_route_table.endpoints.id
}

# ---------- NACL on the app tier (stateless second layer) ----------
# Outbound 443 to anywhere is ALLOWED here on purpose: S3 gateway endpoint traffic goes to S3's public
# IP ranges, and NACLs can't use prefix lists. The internet is unreachable because no route leads there.
resource "aws_network_acl" "app" {
  vpc_id     = aws_vpc.halcyon.id
  subnet_ids = aws_subnet.app[*].id
  tags       = { Name = "${local.name}-app-nacl" }
}

locals {
  nacl_rules = {
    out_https     = { egress = true, rule_number = 100, protocol = "tcp", from = 443, to = 443, cidr = "0.0.0.0/0" }
    out_http_vpc  = { egress = true, rule_number = 110, protocol = "tcp", from = 80, to = 80, cidr = local.vpc_cidr }
    out_ephemeral = { egress = true, rule_number = 120, protocol = "tcp", from = 1024, to = 65535, cidr = local.vpc_cidr }
    out_vxlan     = { egress = true, rule_number = 130, protocol = "udp", from = 4789, to = 4789, cidr = local.vpc_cidr }
    in_ephemeral  = { egress = false, rule_number = 100, protocol = "tcp", from = 1024, to = 65535, cidr = "0.0.0.0/0" }
    in_http_vpc   = { egress = false, rule_number = 110, protocol = "tcp", from = 80, to = 80, cidr = local.vpc_cidr }
    in_vxlan      = { egress = false, rule_number = 130, protocol = "udp", from = 4789, to = 4789, cidr = local.vpc_cidr }
  }
}

resource "aws_network_acl_rule" "app" {
  for_each       = local.nacl_rules
  network_acl_id = aws_network_acl.app.id
  egress         = each.value.egress
  rule_number    = each.value.rule_number
  protocol       = each.value.protocol
  rule_action    = "allow"
  cidr_block     = each.value.cidr
  from_port      = each.value.from
  to_port        = each.value.to
}

# ---------- security groups (stateful first layer) ----------
resource "aws_security_group" "app" {
  name        = "${local.name}-app"
  description = "Claims assistant: may talk only to the endpoint ENIs and to S3 through the gateway endpoint"
  vpc_id      = aws_vpc.halcyon.id
  # No inline rules: Terraform removes AWS's default allow-all egress.
}

resource "aws_security_group" "endpoints" {
  name        = "${local.name}-endpoints"
  description = "Interface endpoints: HTTPS from the app tier only"
  vpc_id      = aws_vpc.halcyon.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_endpoints" {
  security_group_id            = aws_security_group.app.id
  description                  = "HTTPS to interface endpoints"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.endpoints.id
}

resource "aws_vpc_security_group_egress_rule" "app_to_s3" {
  security_group_id = aws_security_group.app.id
  description       = "HTTPS to S3 via the gateway endpoint (AWS-managed prefix list)"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_from_app" {
  security_group_id            = aws_security_group.endpoints.id
  description                  = "HTTPS from the app tier"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.app.id
}

# A free ENI used as the source for Reachability Analyzer: it carries the app tier's security group.
resource "aws_network_interface" "probe" {
  subnet_id       = aws_subnet.app[0].id
  security_groups = [aws_security_group.app.id]
  description     = "Reachability Analyzer probe for the claims app tier"
  tags            = { Name = "${local.name}-probe" }
}

# ---------------------------------------------------------------------------
# VPC Block Public Access: an account-and-region guard so no future IGW route can open a door.
# ---------------------------------------------------------------------------
resource "aws_vpc_block_public_access_options" "region" {
  count                       = var.enable_vpc_block_public_access ? 1 : 0
  internet_gateway_block_mode = "block-bidirectional"

  lifecycle {
    precondition {
      condition     = !var.legacy_open_egress
      error_message = "Block Public Access would block the legacy NAT design. Turn one of them off."
    }
  }
}
