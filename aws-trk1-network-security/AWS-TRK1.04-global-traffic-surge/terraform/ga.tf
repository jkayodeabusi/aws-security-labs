# ---------------------------------------------------------------------------
# Global Accelerator: two static anycast IPs for insurers' systems, ALB endpoints in both Regions.
# It fails over on endpoint health, without waiting for anyone's DNS cache. It can't front API Gateway.
# ---------------------------------------------------------------------------
resource "aws_globalaccelerator_accelerator" "partners" {
  provider        = aws.west
  count           = var.enable_global_accelerator ? 1 : 0
  name            = "${local.name}-partners"
  ip_address_type = "IPV4"
  enabled         = true
}

resource "aws_globalaccelerator_listener" "http" {
  provider        = aws.west
  count           = var.enable_global_accelerator ? 1 : 0
  accelerator_arn = aws_globalaccelerator_accelerator.partners[0].arn
  protocol        = "TCP"
  port_range {
    from_port = 80
    to_port   = 80
  }
}

resource "aws_globalaccelerator_endpoint_group" "a" {
  provider                = aws.west
  count                   = var.enable_global_accelerator ? 1 : 0
  listener_arn            = aws_globalaccelerator_listener.http[0].arn
  endpoint_group_region   = "us-east-1"
  traffic_dial_percentage = 100
  endpoint_configuration {
    endpoint_id                    = module.region_a.alb_arn
    weight                         = 100
    client_ip_preservation_enabled = true
  }
}

resource "aws_globalaccelerator_endpoint_group" "b" {
  provider                = aws.west
  count                   = var.enable_global_accelerator && var.enable_second_region ? 1 : 0
  listener_arn            = aws_globalaccelerator_listener.http[0].arn
  endpoint_group_region   = "us-west-2"
  traffic_dial_percentage = 100
  endpoint_configuration {
    endpoint_id                    = module.region_b[0].alb_arn
    weight                         = 100
    client_ip_preservation_enabled = true
  }
}

resource "aws_route53_record" "partners" {
  count   = var.enable_global_accelerator ? 1 : 0
  zone_id = aws_route53_zone.hailwatch.zone_id
  name    = "partners.${var.zone_name}"
  type    = "A"
  alias {
    name                   = aws_globalaccelerator_accelerator.partners[0].dns_name
    zone_id                = aws_globalaccelerator_accelerator.partners[0].hosted_zone_id
    evaluate_target_health = true
  }
}
