# LINE 4 · Overlapping ranges still talk: VPC Lattice (app layer, by name, auth policy on every call).
# LINE 6 · The agent's tools: each MCP tool server is its own Lattice service with its own auth policy.

resource "aws_vpclattice_service_network" "group" {
  name      = "${var.name_prefix}-group"
  auth_type = "AWS_IAM"
}

# Service network policy: only signed requests from principals in this account. An unsigned (anonymous) request
# has no principal account, so it's denied here before any service policy is read.
resource "aws_vpclattice_auth_policy" "network" {
  resource_identifier = aws_vpclattice_service_network.group.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "vpc-lattice-svcs:Invoke"
      Resource  = "*"
      Condition = { StringEquals = { "aws:PrincipalAccount" = local.account } }
    }]
  })
}

# Both 10.40.0.0/16 VPCs join the same service network. Clients reach Lattice on link-local addresses,
# so the overlap never matters.
resource "aws_security_group" "lattice_assoc" {
  for_each    = toset(["claims", "rival_policy"])
  name        = "${var.name_prefix}-${each.key}-lattice"
  description = "Who in this VPC may send traffic into the service network"
  vpc_id      = aws_vpc.this[each.key].id
  tags        = { Name = "${var.name_prefix}-${each.key}-lattice" }
}

resource "aws_vpc_security_group_ingress_rule" "lattice_assoc" {
  for_each          = aws_security_group.lattice_assoc
  security_group_id = each.value.id
  cidr_ipv4         = local.vpcs[each.key].cidr
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  description       = "HTTPS from this VPC"
}

resource "aws_vpclattice_service_network_vpc_association" "this" {
  for_each                   = aws_security_group.lattice_assoc
  vpc_identifier             = aws_vpc.this[each.key].id
  service_network_identifier = aws_vpclattice_service_network.group.id
  security_group_ids         = [each.value.id]
}

# ---------------------------------------------------------------- services
locals {
  # who may call each service (on top of the network policy)
  lattice_services = {
    policy           = { allowed = ["claims_app", "agent"], payout = false }
    policy-lookup    = { allowed = ["agent", "claims_app"], payout = false }
    claim-history    = { allowed = ["agent"], payout = false }
    authorise-payout = { allowed = ["agent"], payout = true } # + must come from the claims (prod) VPC
  }
  mcp_tools = {
    policy-lookup    = "policy_lookup"
    claim-history    = "claim_history"
    authorise-payout = "authorise_payout"
  }
}

resource "aws_vpclattice_service" "svc" {
  for_each  = local.lattice_services
  name      = "${var.name_prefix}-${each.key}"
  auth_type = "AWS_IAM"
}

resource "aws_vpclattice_auth_policy" "svc" {
  for_each            = local.lattice_services
  resource_identifier = aws_vpclattice_service.svc[each.key].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [merge({
      Effect    = "Allow"
      Principal = { AWS = [for r in each.value.allowed : aws_iam_role.caller[r].arn] }
      Action    = "vpc-lattice-svcs:Invoke"
      Resource  = "*"
      }, each.value.payout ? {
      Condition = { StringEquals = { "vpc-lattice-svcs:SourceVpc" = aws_vpc.this["claims"].id } }
    } : {})]
  })
}

resource "aws_vpclattice_service_network_service_association" "svc" {
  for_each                   = aws_vpclattice_service.svc
  service_identifier         = each.value.id
  service_network_identifier = aws_vpclattice_service_network.group.id
}

# --- the rival's policy service: an instance target inside the overlapping 10.40.0.0/16 VPC
resource "aws_vpclattice_target_group" "policy" {
  name = "${var.name_prefix}-policy"
  type = "INSTANCE"
  config {
    vpc_identifier   = aws_vpc.this["rival_policy"].id
    port             = 8080
    protocol         = "HTTP"
    protocol_version = "HTTP1"
    health_check {
      enabled  = true
      path     = "/"
      protocol = "HTTP"
      port     = 8080
    }
  }
}

resource "aws_vpclattice_target_group_attachment" "policy" {
  target_group_identifier = aws_vpclattice_target_group.policy.id
  target {
    id   = aws_instance.server["rival_policy"].id
    port = 8080
  }
}

# --- the claims agent's MCP tool servers: Lambda targets
data "archive_file" "mcp" {
  type        = "zip"
  source_file = "${path.module}/../app/mcp_tool.py"
  output_path = "${path.module}/build/mcp_tool.zip"
}

resource "aws_iam_role" "mcp" {
  name = "${var.name_prefix}-mcp-tools"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "mcp_logs" {
  role       = aws_iam_role.mcp.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "mcp" {
  for_each         = local.mcp_tools
  function_name    = "${var.name_prefix}-mcp-${each.key}"
  role             = aws_iam_role.mcp.arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "mcp_tool.handler"
  filename         = data.archive_file.mcp.output_path
  source_code_hash = data.archive_file.mcp.output_base64sha256
  timeout          = 10
  environment { variables = { TOOL_NAME = each.value } }
}

resource "aws_vpclattice_target_group" "mcp" {
  for_each = local.mcp_tools
  name     = "${var.name_prefix}-mcp-${each.key}"
  type     = "LAMBDA" # event structure V1 (default): headers are plain strings
}

resource "aws_lambda_permission" "mcp_from_lattice" {
  for_each      = local.mcp_tools
  statement_id  = "AllowVpcLattice"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.mcp[each.key].function_name
  principal     = "vpc-lattice.amazonaws.com"
  source_arn    = aws_vpclattice_target_group.mcp[each.key].arn
}

resource "aws_vpclattice_target_group_attachment" "mcp" {
  for_each                = local.mcp_tools
  target_group_identifier = aws_vpclattice_target_group.mcp[each.key].id
  target { id = aws_lambda_function.mcp[each.key].arn }
  depends_on = [aws_lambda_permission.mcp_from_lattice]
}

# --- one HTTPS listener per service (Lattice provides the certificate for its default domain)
resource "aws_vpclattice_listener" "svc" {
  for_each           = local.lattice_services
  name               = "https"
  protocol           = "HTTPS"
  port               = 443
  service_identifier = aws_vpclattice_service.svc[each.key].id
  default_action {
    forward {
      target_groups {
        target_group_identifier = each.key == "policy" ? aws_vpclattice_target_group.policy.id : aws_vpclattice_target_group.mcp[each.key].id
        weight                  = 100
      }
    }
  }
}
