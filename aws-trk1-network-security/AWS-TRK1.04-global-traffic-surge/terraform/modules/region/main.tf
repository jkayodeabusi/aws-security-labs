# One HailWatch Region: a public VPC, the app (Lambda) behind an ALB (HTTP routing) and an NLB (TCP for the
# partner feed, forwarding to the ALB), and the regional REST API with its health route.
terraform {
  required_providers {
    aws     = { source = "hashicorp/aws" }
    archive = { source = "hashicorp/archive" }
  }
}

variable "name" { type = string }
variable "cidr" { type = string }
variable "unhealthy" {
  type    = bool
  default = false
}
variable "slow_ms" {
  type    = number
  default = 0
}
variable "app_zip" { type = string }
variable "app_hash" { type = string }
variable "nlb_eips" {
  description = "Give the NLB static public IPs (the partner path's address for Network Synthetic Monitor)."
  type        = bool
  default     = false
}

data "aws_region" "this" {}
data "aws_availability_zones" "az" { state = "available" }
data "aws_partition" "p" {}
data "aws_caller_identity" "me" {}

locals {
  region = data.aws_region.this.region
  azs    = slice(data.aws_availability_zones.az.names, 0, 2)
}

# ---------------------------------------------------------------- network
resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

resource "aws_subnet" "public" {
  count             = 2
  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet(var.cidr, 8, count.index)
  availability_zone = local.azs[count.index]
  tags              = { Name = "${var.name}-public-${count.index}" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ---------------------------------------------------------------- the app (reports service)
data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "app" {
  name               = "${var.name}-app"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "app_logs" {
  role       = aws_iam_role.app.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/aws/lambda/${var.name}-app"
  retention_in_days = 7
}

resource "aws_lambda_function" "app" {
  function_name    = "${var.name}-app"
  role             = aws_iam_role.app.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "app.handler"
  filename         = var.app_zip
  source_code_hash = var.app_hash
  timeout          = 15
  memory_size      = 128
  environment {
    variables = {
      FORCE_UNHEALTHY = tostring(var.unhealthy) # the stress test flips this
      SLOW_MS         = tostring(var.slow_ms)   # the "it's slow" scenario
    }
  }
  depends_on = [aws_iam_role_policy_attachment.app_logs, aws_cloudwatch_log_group.app]
}

# ---------------------------------------------------------------- ALB (layer 7)
resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "ALB: HTTP from the internet"
  vpc_id      = aws_vpc.this.id
  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    description = "To the app"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_lb" "alb" {
  name               = "${var.name}-alb"
  load_balancer_type = "application"
  subnets            = aws_subnet.public[*].id
  security_groups    = [aws_security_group.alb.id]
}

resource "aws_lb_target_group" "app" {
  name        = "${var.name}-app"
  target_type = "lambda"
  health_check {
    enabled             = true
    path                = "/health"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
    matcher             = "200"
  }
}

resource "aws_lambda_permission" "alb" {
  statement_id  = "AllowALB"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.app.function_name
  principal     = "elasticloadbalancing.amazonaws.com"
  source_arn    = aws_lb_target_group.app.arn
}

resource "aws_lb_target_group_attachment" "app" {
  target_group_arn = aws_lb_target_group.app.arn
  target_id        = aws_lambda_function.app.arn
  depends_on       = [aws_lambda_permission.alb]
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

# ---------------------------------------------------------------- NLB (layer 4), forwarding to the ALB
resource "aws_eip" "nlb" {
  count  = var.nlb_eips ? 2 : 0
  domain = "vpc"
  tags   = { Name = "${var.name}-nlb-${count.index}" }
}

resource "aws_lb" "nlb" {
  name                             = "${var.name}-nlb"
  load_balancer_type               = "network"
  enable_cross_zone_load_balancing = true

  dynamic "subnet_mapping" {
    for_each = { for i, s in aws_subnet.public : i => s }
    content {
      subnet_id     = subnet_mapping.value.id
      allocation_id = var.nlb_eips ? aws_eip.nlb[subnet_mapping.key].id : null
    }
  }
}

resource "aws_lb_target_group" "to_alb" {
  name        = "${var.name}-to-alb"
  target_type = "alb"
  port        = 80
  protocol    = "TCP"
  vpc_id      = aws_vpc.this.id
  health_check {
    protocol = "HTTP"
    path     = "/health"
  }
}

resource "aws_lb_target_group_attachment" "to_alb" {
  target_group_arn = aws_lb_target_group.to_alb.arn
  target_id        = aws_lb.alb.arn
  port             = 80
  depends_on       = [aws_lb_listener.http]
}

resource "aws_lb_listener" "tcp" {
  load_balancer_arn = aws_lb.nlb.arn
  port              = 80
  protocol          = "TCP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.to_alb.arn
  }
}

# ---------------------------------------------------------------- the regional API (health route)
resource "aws_api_gateway_rest_api" "api" {
  name = "${var.name}-api"
  endpoint_configuration { types = ["REGIONAL"] }
}

resource "aws_api_gateway_resource" "v1" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_rest_api.api.root_resource_id
  path_part   = "v1"
}

resource "aws_api_gateway_resource" "health" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_resource.v1.id
  path_part   = "health"
}

resource "aws_api_gateway_method" "health" {
  rest_api_id   = aws_api_gateway_rest_api.api.id
  resource_id   = aws_api_gateway_resource.health.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_integration" "health" {
  rest_api_id             = aws_api_gateway_rest_api.api.id
  resource_id             = aws_api_gateway_resource.health.id
  http_method             = aws_api_gateway_method.health.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.app.invoke_arn
}

resource "aws_lambda_permission" "api" {
  statement_id  = "AllowAPI"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.app.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.api.execution_arn}/*/*"
}

output "region" { value = local.region }
output "vpc_id" { value = aws_vpc.this.id }
output "subnet_ids" { value = aws_subnet.public[*].id }
output "subnet_arns" { value = aws_subnet.public[*].arn }
output "alb_arn" { value = aws_lb.alb.arn }
output "alb_dns" { value = aws_lb.alb.dns_name }
output "alb_arn_suffix" { value = aws_lb.alb.arn_suffix }
output "tg_arn_suffix" { value = aws_lb_target_group.app.arn_suffix }
output "nlb_arn" { value = aws_lb.nlb.arn }
output "nlb_dns" { value = aws_lb.nlb.dns_name }
output "nlb_ips" { value = aws_eip.nlb[*].public_ip }
output "app_function" { value = aws_lambda_function.app.function_name }
output "api_id" { value = aws_api_gateway_rest_api.api.id }
output "api_root_id" { value = aws_api_gateway_resource.v1.id }
output "api_execution_arn" { value = aws_api_gateway_rest_api.api.execution_arn }
output "api_health_integration" { value = aws_api_gateway_integration.health.id }

# ---------------------------------------------------------------- the AI API: streamed assessments, per-insurer quotas
variable "analyze_zip" { type = string }
variable "analyze_hash" { type = string }
variable "ledger_table" { type = string }
variable "insurer_keys" {
  description = "insurer name -> API key value (the same value in every Region, so clients fail over transparently)"
  type        = map(string)
  sensitive   = true
}
variable "insurers" {
  description = "insurer names (not sensitive), the keys of insurer_keys"
  type        = list(string)
}
variable "model_id" { type = string }

resource "aws_iam_role" "analyze" {
  name               = "${var.name}-analyze"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "analyze_logs" {
  role       = aws_iam_role.analyze.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "analyze" {
  role = aws_iam_role.analyze.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "Ledger", Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:UpdateItem", "dynamodb:PutItem"],
      Resource = ["arn:${data.aws_partition.p.partition}:dynamodb:${local.region}:${data.aws_caller_identity.me.account_id}:table/${var.ledger_table}"] },
      { Sid = "Model", Effect = "Allow", Action = ["bedrock:InvokeModelWithResponseStream", "bedrock:InvokeModel"],
      Resource = ["arn:${data.aws_partition.p.partition}:bedrock:*::foundation-model/*", "arn:${data.aws_partition.p.partition}:bedrock:*:*:inference-profile/*"] }
    ]
  })
}

resource "aws_cloudwatch_log_group" "analyze" {
  name              = "/aws/lambda/${var.name}-analyze"
  retention_in_days = 7
}

resource "aws_lambda_function" "analyze" {
  function_name    = "${var.name}-analyze"
  role             = aws_iam_role.analyze.arn
  runtime          = "nodejs22.x" # response streaming needs a Node.js managed runtime
  architectures    = ["arm64"]
  handler          = "index.handler"
  filename         = var.analyze_zip
  source_code_hash = var.analyze_hash
  timeout          = 60
  memory_size      = 256
  environment {
    variables = {
      LEDGER_TABLE = var.ledger_table
      MODEL_ID     = var.model_id
      INSURER_KEYS = jsonencode({ for k, v in aws_api_gateway_api_key.insurer : v.id => k })
    }
  }
  depends_on = [aws_iam_role_policy_attachment.analyze_logs, aws_cloudwatch_log_group.analyze]
}

resource "aws_api_gateway_resource" "claims" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_resource.v1.id
  path_part   = "claims"
}

resource "aws_api_gateway_resource" "analyze" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_resource.claims.id
  path_part   = "analyze"
}

resource "aws_api_gateway_method" "analyze" {
  rest_api_id      = aws_api_gateway_rest_api.api.id
  resource_id      = aws_api_gateway_resource.analyze.id
  http_method      = "POST"
  authorization    = "NONE"
  api_key_required = true
}

resource "aws_api_gateway_integration" "analyze" {
  rest_api_id             = aws_api_gateway_rest_api.api.id
  resource_id             = aws_api_gateway_resource.analyze.id
  http_method             = aws_api_gateway_method.analyze.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  # The response-streaming invocation path, and the integration's transfer mode STREAM
  uri                    = "arn:${data.aws_partition.p.partition}:apigateway:${local.region}:lambda:path/2021-11-15/functions/${aws_lambda_function.analyze.arn}/response-streaming-invocations"
  response_transfer_mode = "STREAM"
  timeout_milliseconds   = 60000
}

resource "aws_lambda_permission" "api_analyze" {
  statement_id  = "AllowAPI"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.analyze.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.api.execution_arn}/*/*"
}

resource "aws_api_gateway_deployment" "api" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  triggers = {
    redeploy = sha1(jsonencode([aws_api_gateway_integration.health, aws_api_gateway_integration.analyze, aws_api_gateway_method.analyze]))
  }
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.api.id
  deployment_id = aws_api_gateway_deployment.api.id
  stage_name    = "prod"
}

resource "aws_api_gateway_api_key" "insurer" {
  for_each = toset(var.insurers)
  name     = "${var.name}-${each.key}"
  value    = var.insurer_keys[each.key]
}

resource "aws_api_gateway_usage_plan" "insurers" {
  name = "${var.name}-insurers"
  api_stages {
    api_id = aws_api_gateway_rest_api.api.id
    stage  = aws_api_gateway_stage.prod.stage_name
  }
  throttle_settings {
    rate_limit  = 20 # requests per second per key: the request-rate guard; tokens are guarded by the ledger
    burst_limit = 40
  }
}

resource "aws_api_gateway_usage_plan_key" "insurer" {
  for_each      = aws_api_gateway_api_key.insurer
  key_id        = each.value.id
  key_type      = "API_KEY"
  usage_plan_id = aws_api_gateway_usage_plan.insurers.id
}

output "api_url" { value = aws_api_gateway_stage.prod.invoke_url }
output "api_host" { value = "${aws_api_gateway_rest_api.api.id}.execute-api.${local.region}.amazonaws.com" }
output "analyze_function" { value = aws_lambda_function.analyze.function_name }

# The NLB's private address in each subnet (Network Synthetic Monitor probes run from private interfaces, so they
# measure private paths: the lab uses this address as the partner's private gateway).
data "aws_network_interface" "nlb" {
  count = length(aws_subnet.public)
  filter {
    name   = "description"
    values = ["ELB ${aws_lb.nlb.arn_suffix}"]
  }
  filter {
    name   = "subnet-id"
    values = [aws_subnet.public[count.index].id]
  }
}
output "nlb_private_ips" { value = data.aws_network_interface.nlb[*].private_ip }
