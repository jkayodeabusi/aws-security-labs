# ---------------------------------------------------------------------------
# The links: transit gateway, Site-to-Site VPN (two tunnels, BGP on each), optional Direct Connect gateway.
# ---------------------------------------------------------------------------
resource "aws_ec2_transit_gateway" "hub" {
  description                     = "Halcyon hub: data-centre routes arrive here"
  amazon_side_asn                 = var.tgw_asn
  default_route_table_association = "enable"
  default_route_table_propagation = "enable"
  vpn_ecmp_support                = "enable" # equal AS paths would share both tunnels; the router prepends on tunnel 2
  dns_support                     = "enable"
  tags                            = { Name = "${local.name}-hub" }
}

resource "aws_customer_gateway" "dc" {
  bgp_asn    = var.dc_asn
  ip_address = aws_eip.router.public_ip
  type       = "ipsec.1"
  tags       = { Name = "${local.name}-datacentre" }
}

# Pre-shared keys: 8-64 letters and digits, must not start with 0 (hence the "k" prefix).
resource "random_password" "psk1" {
  length  = 31
  special = false
}

resource "random_password" "psk2" {
  length  = 31
  special = false
}

resource "aws_cloudwatch_log_group" "vpn" {
  name              = "/halcyon/trk103/vpn-tunnels"
  retention_in_days = 7
}

resource "aws_vpn_connection" "dc" {
  customer_gateway_id = aws_customer_gateway.dc.id
  transit_gateway_id  = aws_ec2_transit_gateway.hub.id
  type                = "ipsec.1"
  static_routes_only  = false # BGP decides

  tunnel1_inside_cidr   = "169.254.21.0/30"
  tunnel2_inside_cidr   = "169.254.22.0/30"
  tunnel1_preshared_key = "k${random_password.psk1.result}"
  tunnel2_preshared_key = "k${random_password.psk2.result}"

  tunnel1_ike_versions = ["ikev2"]
  tunnel2_ike_versions = ["ikev2"]

  tunnel1_log_options {
    cloudwatch_log_options {
      log_enabled       = true
      log_group_arn     = aws_cloudwatch_log_group.vpn.arn
      log_output_format = "json"
    }
  }
  tunnel2_log_options {
    cloudwatch_log_options {
      log_enabled       = true
      log_group_arn     = aws_cloudwatch_log_group.vpn.arn
      log_output_format = "json"
    }
  }

  tags = { Name = "${local.name}-datacentre-vpn" }
}

# ---------------------------------------------------------------------------
# Direct Connect: the primary path once a circuit exists. The gateway and its association with the
# transit gateway are real; the transit VIF needs a physical connection, so it's configuration only.
# ---------------------------------------------------------------------------
resource "aws_dx_gateway" "dc" {
  count           = var.enable_dx_resources ? 1 : 0
  name            = "${local.name}-dxgw"
  amazon_side_asn = tostring(var.dx_gateway_asn)
}

resource "aws_dx_gateway_association" "hub" {
  count                 = var.enable_dx_resources ? 1 : 0
  dx_gateway_id         = aws_dx_gateway.dc[0].id
  associated_gateway_id = aws_ec2_transit_gateway.hub.id
  allowed_prefixes      = [local.claims_cidr] # what AWS advertises to the data centre over Direct Connect

  timeouts {
    create = "40m"
    delete = "40m"
  }
}
