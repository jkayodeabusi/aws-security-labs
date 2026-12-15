# ---------------------------------------------------------------------------
# The claims assistant: a Lambda function inside the app tier. It can reach Bedrock and S3 only through endpoints.
# ---------------------------------------------------------------------------
data "archive_file" "assistant" {
  type        = "zip"
  source_file = "${path.module}/../app/claims_assistant.py"
  output_path = "${path.module}/.build/claims_assistant.zip"
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "assistant" {
  name               = "${local.name}-assistant"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "assistant_vpc" {
  role       = aws_iam_role.assistant.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "assistant" {
  role = aws_iam_role.assistant.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "QueryClaimsKB", Effect = "Allow", Action = ["bedrock:Retrieve"], Resource = [aws_bedrockagent_knowledge_base.claims.arn] },
      { Sid = "Generate", Effect = "Allow", Action = ["bedrock:RetrieveAndGenerate"], Resource = "*" },
      { Sid = "ApprovedModel", Effect = "Allow", Action = ["bedrock:InvokeModel", "bedrock:GetInferenceProfile"], Resource = local.model_resource_arns },
      { Sid = "ListClaimDocs", Effect = "Allow", Action = ["s3:ListBucket"], Resource = [aws_s3_bucket.claims_docs.arn] }
    ]
  })
}

resource "aws_cloudwatch_log_group" "assistant" {
  name              = "/aws/lambda/${local.name}-claims-assistant"
  retention_in_days = 7
}

resource "aws_lambda_function" "assistant" {
  function_name    = "${local.name}-claims-assistant"
  role             = aws_iam_role.assistant.arn
  runtime          = "python3.13"
  handler          = "claims_assistant.handler"
  filename         = data.archive_file.assistant.output_path
  source_code_hash = data.archive_file.assistant.output_base64sha256
  timeout          = 60 # RetrieveAndGenerate can take 20-40 s; a 30 s limit hides Bedrock's real error behind a timeout
  memory_size      = 256

  vpc_config {
    subnet_ids                  = aws_subnet.app[*].id
    security_group_ids          = [aws_security_group.app.id]
    ipv6_allowed_for_dual_stack = true
  }

  environment {
    variables = {
      KB_ID         = aws_bedrockagent_knowledge_base.claims.id
      MODEL_ARN     = local.generation_model_arn
      CLAIMS_BUCKET = aws_s3_bucket.claims_docs.id
    }
  }

  depends_on = [aws_iam_role_policy_attachment.assistant_vpc, aws_cloudwatch_log_group.assistant]
}

# ---------------------------------------------------------------------------
# OPTIONAL (enable_partner_privatelink): Halcyon as a PROVIDER of PrivateLink.
# Brokers get the assistant inside their own VPC: no peering, no shared CIDRs, no internet.
# NLB (the endpoint service front) -> ALB (HTTP to Lambda) -> claims assistant.
# ---------------------------------------------------------------------------
resource "aws_security_group" "alb" {
  count       = var.enable_partner_privatelink ? 1 : 0
  name        = "${local.name}-alb"
  description = "Internal ALB: HTTP from the NLB inside the VPC"
  vpc_id      = aws_vpc.halcyon.id
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_vpc" {
  count             = var.enable_partner_privatelink ? 1 : 0
  security_group_id = aws_security_group.alb[0].id
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = local.vpc_cidr
}

resource "aws_lb" "alb" {
  count              = var.enable_partner_privatelink ? 1 : 0
  name               = "${local.name}-alb"
  internal           = true
  load_balancer_type = "application"
  subnets            = aws_subnet.app[*].id
  idle_timeout       = 90 # longer than the assistant's 60 s Lambda limit
  security_groups    = [aws_security_group.alb[0].id]
}

resource "aws_lb_target_group" "lambda" {
  count       = var.enable_partner_privatelink ? 1 : 0
  name        = "${local.name}-lambda"
  target_type = "lambda"
}

resource "aws_lambda_permission" "alb" {
  count         = var.enable_partner_privatelink ? 1 : 0
  statement_id  = "AllowInternalAlb"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.assistant.function_name
  principal     = "elasticloadbalancing.amazonaws.com"
  source_arn    = aws_lb_target_group.lambda[0].arn
}

resource "aws_lb_target_group_attachment" "lambda" {
  count            = var.enable_partner_privatelink ? 1 : 0
  target_group_arn = aws_lb_target_group.lambda[0].arn
  target_id        = aws_lambda_function.assistant.arn
  depends_on       = [aws_lambda_permission.alb]
}

resource "aws_lb_listener" "alb" {
  count             = var.enable_partner_privatelink ? 1 : 0
  load_balancer_arn = aws_lb.alb[0].arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.lambda[0].arn
  }
}

resource "aws_lb" "nlb" {
  count              = var.enable_partner_privatelink ? 1 : 0
  name               = "${local.name}-nlb"
  internal           = true
  load_balancer_type = "network"
  subnets            = aws_subnet.app[*].id
}

resource "aws_lb_target_group" "alb" {
  count       = var.enable_partner_privatelink ? 1 : 0
  name        = "${local.name}-to-alb"
  target_type = "alb"
  protocol    = "TCP"
  port        = 80
  vpc_id      = aws_vpc.halcyon.id
}

resource "aws_lb_target_group_attachment" "alb" {
  count            = var.enable_partner_privatelink ? 1 : 0
  target_group_arn = aws_lb_target_group.alb[0].arn
  target_id        = aws_lb.alb[0].arn
  port             = 80
  depends_on       = [aws_lb_listener.alb]
}

resource "aws_lb_listener" "nlb" {
  count             = var.enable_partner_privatelink ? 1 : 0
  load_balancer_arn = aws_lb.nlb[0].arn
  port              = 80
  protocol          = "TCP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.alb[0].arn
  }
}

resource "aws_vpc_endpoint_service" "assistant" {
  count                      = var.enable_partner_privatelink ? 1 : 0
  acceptance_required        = false
  network_load_balancer_arns = [aws_lb.nlb[0].arn]
  allowed_principals         = ["arn:${local.partition}:iam::${local.account}:root"] # in real life: the broker's account
  tags                       = { Name = "${local.name}-claims-assistant-service" }
}

# ---------- the broker partner's side (a separate VPC, deliberately the SAME CIDR) ----------
resource "aws_vpc" "partner" {
  count                = var.enable_partner_privatelink ? 1 : 0
  cidr_block           = var.partner_vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-broker-partner-vpc" }
}

resource "aws_subnet" "partner" {
  count             = var.enable_partner_privatelink ? var.az_count : 0
  vpc_id            = aws_vpc.partner[0].id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.partner_vpc_cidr, 8, count.index)
  tags              = { Name = "${local.name}-partner-${local.azs[count.index]}" }
}

resource "aws_security_group" "partner_client" {
  count       = var.enable_partner_privatelink ? 1 : 0
  name        = "${local.name}-partner-client"
  description = "Broker client: HTTP to the PrivateLink endpoint only"
  vpc_id      = aws_vpc.partner[0].id
}

resource "aws_security_group" "partner_endpoint" {
  count       = var.enable_partner_privatelink ? 1 : 0
  name        = "${local.name}-partner-endpoint"
  description = "PrivateLink endpoint ENIs in the broker VPC"
  vpc_id      = aws_vpc.partner[0].id
}

resource "aws_vpc_security_group_egress_rule" "partner_client_to_endpoint" {
  count                        = var.enable_partner_privatelink ? 1 : 0
  security_group_id            = aws_security_group.partner_client[0].id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  referenced_security_group_id = aws_security_group.partner_endpoint[0].id
}

resource "aws_vpc_security_group_ingress_rule" "partner_endpoint_from_client" {
  count                        = var.enable_partner_privatelink ? 1 : 0
  security_group_id            = aws_security_group.partner_endpoint[0].id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  referenced_security_group_id = aws_security_group.partner_client[0].id
}

resource "aws_vpc_endpoint" "partner_to_assistant" {
  count              = var.enable_partner_privatelink ? 1 : 0
  vpc_id             = aws_vpc.partner[0].id
  service_name       = aws_vpc_endpoint_service.assistant[0].service_name
  vpc_endpoint_type  = "Interface"
  subnet_ids         = aws_subnet.partner[*].id
  security_group_ids = [aws_security_group.partner_endpoint[0].id]
  tags               = { Name = "${local.name}-broker-to-halcyon-assistant" }
}

data "archive_file" "broker_client" {
  count       = var.enable_partner_privatelink ? 1 : 0
  type        = "zip"
  source_file = "${path.module}/../app/broker_client.py"
  output_path = "${path.module}/.build/broker_client.zip"
}

resource "aws_iam_role" "broker_client" {
  count              = var.enable_partner_privatelink ? 1 : 0
  name               = "${local.name}-broker-client"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "broker_client_vpc" {
  count      = var.enable_partner_privatelink ? 1 : 0
  role       = aws_iam_role.broker_client[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_lambda_function" "broker_client" {
  count            = var.enable_partner_privatelink ? 1 : 0
  function_name    = "${local.name}-broker-client"
  role             = aws_iam_role.broker_client[0].arn
  runtime          = "python3.13"
  handler          = "broker_client.handler"
  filename         = data.archive_file.broker_client[0].output_path
  source_code_hash = data.archive_file.broker_client[0].output_base64sha256
  timeout          = 70

  vpc_config {
    subnet_ids         = aws_subnet.partner[*].id
    security_group_ids = [aws_security_group.partner_client[0].id]
  }

  environment {
    variables = {
      ENDPOINT_DNS = aws_vpc_endpoint.partner_to_assistant[0].dns_entry[0].dns_name
    }
  }

  depends_on = [aws_iam_role_policy_attachment.broker_client_vpc]
}
