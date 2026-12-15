# ---------------------------------------------------------------------------
# Door 2 · notebook egress. The research VPC has no internet gateway; its only way out is the transit
# gateway to the inspection VPC, where Network Firewall allows TLS to approved names and drops the rest.
# DNS Firewall answers only approved names. One AZ to keep the lab cheap (production: one per AZ).
# ---------------------------------------------------------------------------
data "aws_availability_zones" "az" { state = "available" }
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

locals {
  d2         = var.enable_door2 ? 1 : 0
  az         = data.aws_availability_zones.az.names[0]
  research   = "10.61.0.0/16"
  inspection = "10.60.0.0/16"
}

# ---------------------------------------------------------------- research VPC (the notebook)
resource "aws_vpc" "research" {
  count                = local.d2
  cidr_block           = local.research
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-research" }
}

resource "aws_subnet" "notebook" {
  count             = local.d2
  vpc_id            = aws_vpc.research[0].id
  cidr_block        = "10.61.1.0/24"
  availability_zone = local.az
  tags              = { Name = "${local.name}-notebook" }
}

resource "aws_subnet" "research_tgw" {
  count             = local.d2
  vpc_id            = aws_vpc.research[0].id
  cidr_block        = "10.61.0.0/28"
  availability_zone = local.az
  tags              = { Name = "${local.name}-research-tgw" }
}

resource "aws_route_table" "notebook" {
  count  = local.d2
  vpc_id = aws_vpc.research[0].id
  tags   = { Name = "${local.name}-notebook" }
}

resource "aws_route" "notebook_default" {
  count                  = var.enable_door2 && !var.break_bypass ? 1 : 0
  route_table_id         = aws_route_table.notebook[0].id
  destination_cidr_block = "0.0.0.0/0"
  transit_gateway_id     = aws_ec2_transit_gateway.egress[0].id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.research]
}

resource "aws_route_table_association" "notebook" {
  count          = local.d2
  subnet_id      = aws_subnet.notebook[0].id
  route_table_id = aws_route_table.notebook[0].id
}

# ---------------------------------------------------------------- break_bypass: the mistake NAA must find
resource "aws_internet_gateway" "bypass" {
  count  = var.enable_door2 && var.break_bypass ? 1 : 0
  vpc_id = aws_vpc.research[0].id
  tags   = { Name = "${local.name}-research-BYPASS" }
}

resource "aws_route" "bypass" {
  count                  = var.enable_door2 && var.break_bypass ? 1 : 0
  route_table_id         = aws_route_table.notebook[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.bypass[0].id
}

resource "aws_eip" "bypass" {
  count      = var.enable_door2 && var.break_bypass ? 1 : 0
  domain     = "vpc"
  instance   = aws_instance.notebook[0].id
  tags       = { Name = "${local.name}-notebook-BYPASS" }
  depends_on = [aws_internet_gateway.bypass]
}

# ---------------------------------------------------------------- the notebook host (EC2 stand-in for a managed notebook)
resource "aws_iam_role" "notebook" {
  count = local.d2
  name  = "${local.name}-notebook"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "notebook_ssm" {
  count      = local.d2
  role       = aws_iam_role.notebook[0].name
  policy_arn = "arn:${local.part}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "notebook_bedrock" {
  count = local.d2
  role  = aws_iam_role.notebook[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["bedrock:InvokeModel"],
    Resource = ["arn:${local.part}:bedrock:*::foundation-model/*", "arn:${local.part}:bedrock:*:${local.account}:inference-profile/*"] }]
  })
}

resource "aws_iam_instance_profile" "notebook" {
  count = local.d2
  name  = "${local.name}-notebook"
  role  = aws_iam_role.notebook[0].name
}

resource "aws_security_group" "notebook" {
  count       = local.d2
  name        = "${local.name}-notebook"
  description = "Notebook host: outbound only (the firewall decides what leaves)"
  vpc_id      = aws_vpc.research[0].id
  egress {
    description = "All outbound: inspected by Network Firewall"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "notebook" {
  count                  = local.d2
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = "t4g.micro"
  subnet_id              = aws_subnet.notebook[0].id
  vpc_security_group_ids = [aws_security_group.notebook[0].id]
  iam_instance_profile   = aws_iam_instance_profile.notebook[0].name
  metadata_options { http_tokens = "required" }
  tags       = { Name = "${local.name}-notebook-host" }
  depends_on = [aws_route.notebook_default, aws_networkfirewall_firewall.egress, aws_route53_resolver_firewall_rule_group_association.research]
}

# ---------------------------------------------------------------- transit gateway: all research egress to inspection
resource "aws_ec2_transit_gateway" "egress" {
  count                           = local.d2
  description                     = "ObttivityAI central egress"
  default_route_table_association = "disable"
  default_route_table_propagation = "disable"
  tags                            = { Name = "${local.name}-egress" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "research" {
  count                                           = local.d2
  transit_gateway_id                              = aws_ec2_transit_gateway.egress[0].id
  vpc_id                                          = aws_vpc.research[0].id
  subnet_ids                                      = [aws_subnet.research_tgw[0].id]
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  tags                                            = { Name = "${local.name}-research" }
}

resource "aws_ec2_transit_gateway_vpc_attachment" "inspection" {
  count                                           = local.d2
  transit_gateway_id                              = aws_ec2_transit_gateway.egress[0].id
  vpc_id                                          = aws_vpc.inspection[0].id
  subnet_ids                                      = [aws_subnet.insp_tgw[0].id]
  appliance_mode_support                          = "enable" # keep both directions of a flow on the same firewall endpoint
  transit_gateway_default_route_table_association = false
  transit_gateway_default_route_table_propagation = false
  tags                                            = { Name = "${local.name}-inspection" }
}

resource "aws_ec2_transit_gateway_route_table" "spokes" {
  count              = local.d2
  transit_gateway_id = aws_ec2_transit_gateway.egress[0].id
  tags               = { Name = "${local.name}-spokes" }
}

resource "aws_ec2_transit_gateway_route_table" "inspection" {
  count              = local.d2
  transit_gateway_id = aws_ec2_transit_gateway.egress[0].id
  tags               = { Name = "${local.name}-inspection" }
}

resource "aws_ec2_transit_gateway_route_table_association" "research" {
  count                          = local.d2
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.research[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes[0].id
}

resource "aws_ec2_transit_gateway_route_table_association" "inspection" {
  count                          = local.d2
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.inspection[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.inspection[0].id
}

resource "aws_ec2_transit_gateway_route" "spokes_default" {
  count                          = local.d2
  destination_cidr_block         = "0.0.0.0/0"
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.inspection[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.spokes[0].id
}

resource "aws_ec2_transit_gateway_route" "inspection_to_research" {
  count                          = local.d2
  destination_cidr_block         = local.research
  transit_gateway_attachment_id  = aws_ec2_transit_gateway_vpc_attachment.research[0].id
  transit_gateway_route_table_id = aws_ec2_transit_gateway_route_table.inspection[0].id
}

# ---------------------------------------------------------------- inspection VPC: TGW subnet -> firewall -> NAT -> IGW
resource "aws_vpc" "inspection" {
  count      = local.d2
  cidr_block = local.inspection
  tags       = { Name = "${local.name}-inspection" }
}

resource "aws_internet_gateway" "inspection" {
  count  = local.d2
  vpc_id = aws_vpc.inspection[0].id
  tags   = { Name = "${local.name}-inspection" }
}

resource "aws_subnet" "insp_tgw" {
  count             = local.d2
  vpc_id            = aws_vpc.inspection[0].id
  cidr_block        = "10.60.0.0/28"
  availability_zone = local.az
  tags              = { Name = "${local.name}-insp-tgw" }
}

resource "aws_subnet" "insp_fw" {
  count             = local.d2
  vpc_id            = aws_vpc.inspection[0].id
  cidr_block        = "10.60.0.16/28"
  availability_zone = local.az
  tags              = { Name = "${local.name}-insp-firewall" }
}

resource "aws_subnet" "insp_public" {
  count             = local.d2
  vpc_id            = aws_vpc.inspection[0].id
  cidr_block        = "10.60.0.32/28"
  availability_zone = local.az
  tags              = { Name = "${local.name}-insp-public" }
}

resource "aws_eip" "nat" {
  count  = local.d2
  domain = "vpc"
  tags   = { Name = "${local.name}-nat" }
}

resource "aws_nat_gateway" "egress" {
  count         = local.d2
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.insp_public[0].id
  tags          = { Name = "${local.name}-egress" }
  depends_on    = [aws_internet_gateway.inspection]
}

locals {
  fw_endpoint = var.enable_door2 ? one([for s in aws_networkfirewall_firewall.egress[0].firewall_status[0].sync_states : s.attachment[0].endpoint_id]) : null
}

resource "aws_route_table" "insp_tgw" {
  count  = local.d2
  vpc_id = aws_vpc.inspection[0].id
  route {
    cidr_block      = "0.0.0.0/0"
    vpc_endpoint_id = local.fw_endpoint
  }
  tags = { Name = "${local.name}-insp-tgw" }
}

resource "aws_route_table" "insp_fw" {
  count  = local.d2
  vpc_id = aws_vpc.inspection[0].id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.egress[0].id
  }
  route {
    cidr_block         = local.research
    transit_gateway_id = aws_ec2_transit_gateway.egress[0].id
  }
  tags = { Name = "${local.name}-insp-firewall" }
}

resource "aws_route_table" "insp_public" {
  count  = local.d2
  vpc_id = aws_vpc.inspection[0].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.inspection[0].id
  }
  route {
    cidr_block      = local.research
    vpc_endpoint_id = local.fw_endpoint # return traffic goes back through the firewall
  }
  tags = { Name = "${local.name}-insp-public" }
}

resource "aws_route_table_association" "insp_tgw" {
  count          = local.d2
  subnet_id      = aws_subnet.insp_tgw[0].id
  route_table_id = aws_route_table.insp_tgw[0].id
}

resource "aws_route_table_association" "insp_fw" {
  count          = local.d2
  subnet_id      = aws_subnet.insp_fw[0].id
  route_table_id = aws_route_table.insp_fw[0].id
}

resource "aws_route_table_association" "insp_public" {
  count          = local.d2
  subnet_id      = aws_subnet.insp_public[0].id
  route_table_id = aws_route_table.insp_public[0].id
}

# ---------------------------------------------------------------- Network Firewall: allow-list by name, drop the rest
resource "aws_networkfirewall_rule_group" "allow" {
  count    = local.d2
  name     = "${local.name}-approved-domains"
  type     = "STATEFUL"
  capacity = 100
  rule_group {
    stateful_rule_options { rule_order = "STRICT_ORDER" }
    # Domain lists only inspect traffic FROM $HOME_NET, which defaults to the firewall's own VPC (10.60/16).
    # In a central-inspection design the traffic comes from the spokes, so HOME_NET must include them.
    rule_variables {
      ip_sets {
        key = "HOME_NET"
        ip_set { definition = [local.inspection, local.research] }
      }
    }
    rules_source {
      rules_source_list {
        generated_rules_type = "ALLOWLIST"
        target_types         = ["TLS_SNI", "HTTP_HOST"]
        targets              = var.approved_domains
      }
    }
  }
}

resource "aws_networkfirewall_firewall_policy" "egress" {
  count = local.d2
  name  = "${local.name}-egress"
  firewall_policy {
    stateless_default_actions          = ["aws:forward_to_sfe"]
    stateless_fragment_default_actions = ["aws:forward_to_sfe"]
    stateful_engine_options { rule_order = "STRICT_ORDER" }
    stateful_default_actions = ["aws:drop_established", "aws:alert_established"]
    stateful_rule_group_reference {
      priority     = 1
      resource_arn = aws_networkfirewall_rule_group.allow[0].arn
    }
  }
}

resource "aws_networkfirewall_firewall" "egress" {
  count               = local.d2
  name                = "${local.name}-egress"
  firewall_policy_arn = aws_networkfirewall_firewall_policy.egress[0].arn
  vpc_id              = aws_vpc.inspection[0].id
  subnet_mapping { subnet_id = aws_subnet.insp_fw[0].id }
}

resource "aws_cloudwatch_log_group" "nfw_alert" {
  count             = local.d2
  name              = "/obttivityai/trk105/network-firewall-alert"
  retention_in_days = 7
}

resource "aws_cloudwatch_log_group" "nfw_flow" {
  count             = local.d2
  name              = "/obttivityai/trk105/network-firewall-flow"
  retention_in_days = 7
}

resource "aws_networkfirewall_logging_configuration" "egress" {
  count        = local.d2
  firewall_arn = aws_networkfirewall_firewall.egress[0].arn
  depends_on   = [aws_cloudwatch_log_resource_policy.nfw_delivery]
  logging_configuration {
    log_destination_config {
      log_destination_type = "CloudWatchLogs"
      log_type             = "ALERT"
      log_destination      = { logGroup = aws_cloudwatch_log_group.nfw_alert[0].name }
    }
    log_destination_config {
      log_destination_type = "CloudWatchLogs"
      log_type             = "FLOW"
      log_destination      = { logGroup = aws_cloudwatch_log_group.nfw_flow[0].name }
    }
  }
}

# ---------------------------------------------------------------- DNS Firewall on the research VPC
resource "aws_route53_resolver_firewall_domain_list" "approved" {
  count   = local.d2
  name    = "${local.name}-approved"
  domains = [for d in var.approved_domains : "${d}."]
}

resource "aws_route53_resolver_firewall_domain_list" "everything" {
  count   = local.d2
  name    = "${local.name}-everything-else"
  domains = ["*"]
}

resource "aws_route53_resolver_firewall_rule_group" "research" {
  count = local.d2
  name  = "${local.name}-research"
}

resource "aws_route53_resolver_firewall_rule" "allow" {
  count                   = local.d2
  name                    = "allow-approved"
  action                  = "ALLOW"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.approved[0].id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.research[0].id
  priority                = 100
}

resource "aws_route53_resolver_firewall_rule" "block" {
  count                   = local.d2
  name                    = "block-everything-else"
  action                  = "BLOCK"
  block_response          = "NXDOMAIN"
  firewall_domain_list_id = aws_route53_resolver_firewall_domain_list.everything[0].id
  firewall_rule_group_id  = aws_route53_resolver_firewall_rule_group.research[0].id
  priority                = 200
}

resource "aws_route53_resolver_firewall_rule_group_association" "research" {
  count                  = local.d2
  name                   = "${local.name}-research"
  firewall_rule_group_id = aws_route53_resolver_firewall_rule_group.research[0].id
  vpc_id                 = aws_vpc.research[0].id
  priority               = 101
  depends_on             = [aws_route53_resolver_firewall_rule.allow, aws_route53_resolver_firewall_rule.block]
}

resource "aws_cloudwatch_log_group" "dns" {
  count             = local.d2
  name              = "/obttivityai/trk105/research-dns"
  retention_in_days = 7
}

resource "aws_route53_resolver_query_log_config" "research" {
  count           = local.d2
  name            = "${local.name}-research"
  destination_arn = aws_cloudwatch_log_group.dns[0].arn
}

resource "aws_route53_resolver_query_log_config_association" "research" {
  count                        = local.d2
  resolver_query_log_config_id = aws_route53_resolver_query_log_config.research[0].id
  resource_id                  = aws_vpc.research[0].id
}

# Network Firewall delivers logs through the CloudWatch "vended logs" service, which needs a log resource policy.
# The console adds it for you; with the API it may not exist yet, and the firewall then logs nothing, silently.
resource "aws_cloudwatch_log_resource_policy" "nfw_delivery" {
  count       = local.d2
  policy_name = "${local.name}-nfw-log-delivery"
  policy_document = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AWSLogDeliveryWrite"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource  = ["${aws_cloudwatch_log_group.nfw_alert[0].arn}:*", "${aws_cloudwatch_log_group.nfw_flow[0].arn}:*"]
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.account }
        ArnLike      = { "aws:SourceArn" = "arn:${local.part}:logs:us-east-1:${local.account}:*" }
      }
    }]
  })
}
