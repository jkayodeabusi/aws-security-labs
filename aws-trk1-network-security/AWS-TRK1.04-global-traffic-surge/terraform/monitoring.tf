# ---------------------------------------------------------------------------
# "Is it us or the internet?" Internet Monitor watches customers' internet paths to the CloudFront distribution;
# Network Synthetic Monitor measures the partner path (round-trip time, packet loss) from Region A's subnet.
# ---------------------------------------------------------------------------
resource "aws_internetmonitor_monitor" "customers" {
  count                         = var.enable_internet_monitor ? 1 : 0
  monitor_name                  = "${local.name}-customers"
  resources                     = [aws_cloudfront_distribution.web.arn]
  traffic_percentage_to_monitor = 100
  max_city_networks_to_monitor  = 100
  status                        = "ACTIVE"
}

locals {
  # Partners connect over a private path (VPN or Direct Connect), and Network Synthetic Monitor probes run from
  # private interfaces with no public IP: they can't measure a public address without NAT. The stand-in for the
  # partner's private gateway is Region A's NLB private address. The broken scenario points the probe at
  # 192.0.2.10 (a documentation address nobody answers on), so the probe measures a dead path.
  partner_ip = var.partner_path_broken ? "192.0.2.10" : module.region_a.nlb_private_ips[0]
}

resource "aws_networkmonitor_monitor" "partners" {
  count              = var.enable_network_monitor ? 1 : 0
  monitor_name       = "${local.name}-partners"
  aggregation_period = 30
}

resource "aws_networkmonitor_probe" "partner" {
  count            = var.enable_network_monitor ? 1 : 0
  monitor_name     = aws_networkmonitor_monitor.partners[0].monitor_name
  source_arn       = module.region_a.subnet_arns[0]
  destination      = local.partner_ip
  destination_port = 80
  protocol         = "TCP"
  packet_size      = 56
}
