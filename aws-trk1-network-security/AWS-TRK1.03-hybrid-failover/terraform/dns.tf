# ---------------------------------------------------------------------------
# Hybrid DNS: Resolver endpoints, the forwarding rule, the private zone, query logs, the Profile.
# ---------------------------------------------------------------------------
resource "aws_security_group" "resolver_out" {
  name        = "${local.name}-resolver-outbound"
  description = "Resolver outbound endpoint: DNS to the data-centre DNS only"
  vpc_id      = aws_vpc.claims.id

  dynamic "egress" {
    for_each = toset(["udp", "tcp"])
    content {
      description = "DNS ${egress.value} to the data centre"
      from_port   = 53
      to_port     = 53
      protocol    = egress.value
      cidr_blocks = [local.dc_cidr]
    }
  }
}

resource "aws_security_group" "resolver_in" {
  name        = "${local.name}-resolver-inbound"
  description = "Resolver inbound endpoint: DNS from the data centre only"
  vpc_id      = aws_vpc.claims.id

  dynamic "ingress" {
    for_each = toset(["udp", "tcp"])
    content {
      description = "DNS ${ingress.value} from the data centre"
      from_port   = 53
      to_port     = 53
      protocol    = ingress.value
      cidr_blocks = [local.dc_cidr]
    }
  }
  egress {
    description = "Replies"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [local.dc_cidr]
  }
}

resource "aws_route53_resolver_endpoint" "outbound" {
  name               = "${local.name}-outbound"
  direction          = "OUTBOUND"
  security_group_ids = [aws_security_group.resolver_out.id]
  dynamic "ip_address" {
    for_each = aws_subnet.claims
    content { subnet_id = ip_address.value.id }
  }
}

resource "aws_route53_resolver_endpoint" "inbound" {
  name               = "${local.name}-inbound"
  direction          = "INBOUND"
  security_group_ids = [aws_security_group.resolver_in.id]
  dynamic "ip_address" {
    for_each = { for i, s in aws_subnet.claims : i => s }
    content {
      subnet_id = ip_address.value.id
      ip        = local.inbound_ips[ip_address.key]
    }
  }
}

# halcyon.internal lives in the data centre: forward it there, over the VPN.
resource "aws_route53_resolver_rule" "halcyon" {
  name                 = "${local.name}-halcyon-internal"
  domain_name          = "halcyon.internal"
  rule_type            = "FORWARD"
  resolver_endpoint_id = aws_route53_resolver_endpoint.outbound.id
  target_ip {
    ip   = local.router_ip
    port = 53
  }
}

resource "aws_route53_resolver_rule_association" "claims" {
  resolver_rule_id = aws_route53_resolver_rule.halcyon.id
  vpc_id           = aws_vpc.claims.id
}

# aws.halcyon.internal lives in AWS: the data centre asks the inbound endpoint.
resource "aws_route53_zone" "aws" {
  name          = "aws.halcyon.internal"
  comment       = "Halcyon names that live in AWS (fictional)"
  force_destroy = true
  vpc {
    vpc_id = aws_vpc.claims.id
  }
}

resource "aws_route53_record" "claims_api" {
  zone_id = aws_route53_zone.aws.zone_id
  name    = "claims-api.aws.halcyon.internal"
  type    = "A"
  ttl     = 60
  records = ["10.40.10.100"]
}

# Every lookup from the claims and dev VPCs, logged
resource "aws_cloudwatch_log_group" "dns" {
  name              = "/halcyon/trk103/resolver-queries"
  retention_in_days = 7
}

resource "aws_route53_resolver_query_log_config" "dns" {
  name            = "${local.name}-queries"
  destination_arn = aws_cloudwatch_log_group.dns.arn
}

resource "aws_route53_resolver_query_log_config_association" "claims" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.dns.id
  resource_id                  = aws_vpc.claims.id
}

# ---------------------------------------------------------------------------
# Forty accounts, one DNS setup: the dev VPC has NO route to the data centre and no rule of its own.
# It gets the forwarding rule and the private zone from the Route 53 Profile.
# ---------------------------------------------------------------------------
resource "aws_vpc" "dev" {
  cidr_block           = local.dev_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-dev" }
}

resource "aws_subnet" "dev" {
  count             = 2
  vpc_id            = aws_vpc.dev.id
  cidr_block        = cidrsubnet(local.dev_cidr, 8, 10 + count.index)
  availability_zone = local.azs[count.index]
  tags              = { Name = "${local.name}-dev-${count.index}" }
}

resource "aws_security_group" "dev_check" {
  name        = "${local.name}-dev-dns-check"
  description = "Dev DNS check: no egress (security groups do not filter DNS to the VPC resolver)"
  vpc_id      = aws_vpc.dev.id
}

resource "aws_route53_resolver_query_log_config_association" "dev" {
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.dns.id
  resource_id                  = aws_vpc.dev.id
}

resource "aws_cloudwatch_log_group" "dev_check" {
  name              = "/aws/lambda/${local.name}-dev-dns-check"
  retention_in_days = 7
}

resource "aws_lambda_function" "dev_check" {
  function_name    = "${local.name}-dev-dns-check"
  role             = aws_iam_role.reader.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "probe.handler"
  filename         = data.archive_file.probe.output_path
  source_code_hash = data.archive_file.probe.output_base64sha256
  timeout          = 30
  memory_size      = 128

  vpc_config {
    subnet_ids         = aws_subnet.dev[*].id
    security_group_ids = [aws_security_group.dev_check.id]
  }

  depends_on = [aws_iam_role_policy_attachment.reader_vpc, aws_cloudwatch_log_group.dev_check]
}

resource "aws_route53profiles_profile" "halcyon" {
  count = var.enable_profile ? 1 : 0
  name  = "${local.name}-halcyon-dns"
}

resource "aws_route53profiles_resource_association" "rule" {
  count        = var.enable_profile ? 1 : 0
  name         = "halcyon-internal-forward"
  profile_id   = aws_route53profiles_profile.halcyon[0].id
  resource_arn = aws_route53_resolver_rule.halcyon.arn
}

resource "aws_route53profiles_resource_association" "zone" {
  count        = var.enable_profile ? 1 : 0
  name         = "aws-halcyon-internal-zone"
  profile_id   = aws_route53profiles_profile.halcyon[0].id
  resource_arn = aws_route53_zone.aws.arn
}

resource "aws_route53profiles_association" "dev" {
  count       = var.enable_profile ? 1 : 0
  name        = "dev-vpc"
  profile_id  = aws_route53profiles_profile.halcyon[0].id
  resource_id = aws_vpc.dev.id
  depends_on  = [aws_route53profiles_resource_association.rule, aws_route53profiles_resource_association.zone]
}

resource "aws_ram_resource_share" "profile" {
  count                     = var.enable_profile ? 1 : 0
  name                      = "${local.name}-halcyon-dns-profile"
  allow_external_principals = false
}

resource "aws_ram_resource_association" "profile" {
  count              = var.enable_profile ? 1 : 0
  resource_arn       = aws_route53profiles_profile.halcyon[0].arn
  resource_share_arn = aws_ram_resource_share.profile[0].arn
}

resource "aws_ram_principal_association" "profile" {
  count              = var.enable_profile && var.profile_share_principal != "" ? 1 : 0
  principal          = var.profile_share_principal
  resource_share_arn = aws_ram_resource_share.profile[0].arn
}
