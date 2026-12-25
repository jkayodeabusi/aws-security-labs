# One service on the golden path. The team fills in five values; the rest isn't up for discussion.
terraform {
  required_providers {
    aws     = { source = "hashicorp/aws" }
    archive = { source = "hashicorp/archive" }
  }
}

variable "name" { type = string }
variable "settings" { type = any }
variable "subnets" { type = list(string) }
variable "sg" { type = string }
variable "cluster" { type = string }
variable "code" { type = string }
variable "alerts" { type = string }

locals {
  s       = var.settings
  prod    = local.s.environment == "prod"
  lambda  = local.s.runtime == "lambda" ? 1 : 0
  fargate = local.s.runtime == "fargate" ? 1 : 0
  tags    = { Team = local.s.team, Environment = local.s.environment, Service = var.name }
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/${var.name}"
  retention_in_days = local.prod ? 30 : 3 # the default is forever
  tags              = local.tags
}

# The budget follows the service's own tag. It counts from the day the tag is switched on in Billing.
resource "aws_budgets_budget" "this" {
  name         = var.name
  budget_type  = "COST"
  limit_amount = local.s.monthly_budget
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  cost_filter {
    name   = "TagKeyValue"
    values = ["user:Service$${var.name}"]
  }
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [var.alerts]
  }
  tags = local.tags
}

resource "aws_iam_role" "this" {
  name = var.name
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = local.lambda == 1 ? "lambda.amazonaws.com" : "ecs-tasks.amazonaws.com" }
  }] })
  tags = local.tags
}

resource "aws_iam_role_policy" "this" {
  name   = "write-its-own-log"
  role   = aws_iam_role.this.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.this.arn}:*" }] })
}

# ---- lambda: pays per request, nothing while idle
data "archive_file" "code" {
  type        = "zip"
  source_file = var.code
  output_path = "${path.root}/.build/${var.name}.zip"
}

resource "aws_lambda_function" "this" {
  count            = local.lambda
  function_name    = var.name
  role             = aws_iam_role.this.arn
  runtime          = "python3.13"
  architectures    = [local.s.arch]
  handler          = "score.handler"
  filename         = data.archive_file.code.output_path
  source_code_hash = data.archive_file.code.output_base64sha256
  memory_size      = local.s.memory
  timeout          = 30
  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.this.name
  }
  tags       = local.tags
  depends_on = [aws_iam_role_policy.this]
}

# ---- fargate: pays per hour, so outside production it runs on spare capacity and sleeps at night
resource "aws_ecs_task_definition" "this" {
  count                    = local.fargate
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = max(512, local.s.memory)
  execution_role_arn       = aws_iam_role.this.arn
  runtime_platform {
    cpu_architecture        = local.s.arch == "arm64" ? "ARM64" : "X86_64"
    operating_system_family = "LINUX"
  }
  container_definitions = jsonencode([{
    name = "app", image = "public.ecr.aws/docker/library/python:3.13-slim", essential = true
    # In real life this is the image from your pipeline. Here the code travels in a variable, so there's nothing to build.
    command          = ["python", "-u", "-c", "import os,base64; exec(base64.b64decode(os.environ['CODE'])); worker()"]
    environment      = [{ name = "CODE", value = filebase64(var.code) }]
    logConfiguration = { logDriver = "awslogs", options = { awslogs-group = aws_cloudwatch_log_group.this.name, awslogs-region = "us-east-1", awslogs-stream-prefix = "app" } }
  }])
  tags = local.tags
}

resource "aws_ecs_service" "this" {
  count           = local.fargate
  name            = var.name
  cluster         = var.cluster
  task_definition = aws_ecs_task_definition.this[0].arn
  desired_count   = 1
  propagate_tags  = "SERVICE"
  capacity_provider_strategy {
    capacity_provider = local.prod ? "FARGATE" : "FARGATE_SPOT"
    weight            = 1
  }
  network_configuration {
    subnets          = var.subnets
    security_groups  = [var.sg]
    assign_public_ip = true
  }
  tags = local.tags
  lifecycle { ignore_changes = [desired_count] } # the clock changes it
}

resource "aws_appautoscaling_target" "hours" {
  count              = local.prod ? 0 : local.fargate
  service_namespace  = "ecs"
  resource_id        = "service/${var.cluster}/${aws_ecs_service.this[0].name}"
  scalable_dimension = "ecs:service:DesiredCount"
  min_capacity       = 1
  max_capacity       = 1
  lifecycle { ignore_changes = [min_capacity, max_capacity] }
}

resource "aws_appautoscaling_scheduled_action" "hours" {
  for_each           = local.prod || local.fargate == 0 ? {} : { evening = { cron = "cron(0 19 ? * MON-FRI *)", n = 0 }, morning = { cron = "cron(0 7 ? * MON-FRI *)", n = 1 } }
  name               = each.key
  service_namespace  = aws_appautoscaling_target.hours[0].service_namespace
  resource_id        = aws_appautoscaling_target.hours[0].resource_id
  scalable_dimension = aws_appautoscaling_target.hours[0].scalable_dimension
  schedule           = each.value.cron
  timezone           = "America/Toronto"
  scalable_target_action {
    min_capacity = each.value.n
    max_capacity = each.value.n
  }
}

output "info" {
  value = { name = var.name, runtime = local.s.runtime, team = local.s.team, environment = local.s.environment, log = aws_cloudwatch_log_group.this.name, budget = aws_budgets_budget.this.name, role = aws_iam_role.this.arn }
}
