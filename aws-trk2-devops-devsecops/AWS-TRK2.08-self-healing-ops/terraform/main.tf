data "aws_caller_identity" "me" {}
data "aws_availability_zones" "up" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

# An older Amazon Linux image on purpose, so there is something to patch.
data "aws_ami_ids" "al2023" {
  owners = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-6.1-x86_64"]
  }
}

locals {
  name    = "halcyon-trk208"
  account = data.aws_caller_identity.me.account_id
  ami     = element(data.aws_ami_ids.al2023.ids, min(12, length(data.aws_ami_ids.al2023.ids) - 1))
  docs    = "arn:aws:ssm:${var.region}:${local.account}:automation-definition"
}

resource "random_id" "suffix" {
  byte_length = 4
}

# ---- two claims servers with no way in from outside
resource "aws_vpc" "this" {
  cidr_block           = "10.68.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = local.name }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = "10.68.0.0/24"
  availability_zone       = data.aws_availability_zones.up.names[0]
  map_public_ip_on_launch = true # the agent calls out to Systems Manager; nothing may call in
  tags                    = { Name = "${local.name}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "server" {
  name        = "${local.name}-server"
  description = "Servers: nothing in, everything out"
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_egress_rule" "server" {
  security_group_id = aws_security_group.server.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# The door people open on Fridays. No server uses it, so the drill puts nothing at risk.
resource "aws_security_group" "production" {
  name        = "${local.name}-production"
  description = "Production web tier: HTTPS from anywhere, nothing else"
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.production.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_iam_instance_profile" "server" {
  name = "${local.name}-server"
  role = aws_iam_role.this["server"].name
}

resource "aws_launch_template" "server" {
  name          = "${local.name}-server"
  image_id      = local.ami
  instance_type = "t3.micro"
  iam_instance_profile { arn = aws_iam_instance_profile.server.arn }
  vpc_security_group_ids = [aws_security_group.server.id]
  metadata_options {
    http_tokens = "required"
  }
  license_specification { license_configuration_arn = aws_licensemanager_license_configuration.db.arn }
  # Amazon Linux 2023 only sees the updates of its own release. "latest" lets Patch Manager see all of them.
  user_data = base64encode("#!/bin/bash\necho latest > /etc/dnf/vars/releasever\n")
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = local.name, PatchGroup = local.name, Episode = "AWS-TRK2.08", Project = "halcyon-mutual" }
  }
}

resource "aws_instance" "server" {
  count     = 2
  subnet_id = aws_subnet.public.id
  launch_template {
    id      = aws_launch_template.server.id
    version = aws_launch_template.server.latest_version
  }
  depends_on = [aws_iam_role_policy_attachment.server]
}

# ---- License Manager: we bought two, so the third can't start
resource "aws_iam_service_linked_role" "license" {
  aws_service_name = "license-manager.amazonaws.com"
}

# License Manager says "Service role not found" for a few seconds after the role is made.
resource "time_sleep" "license_role" {
  create_duration = "30s"
  depends_on      = [aws_iam_service_linked_role.license]
}

resource "aws_licensemanager_license_configuration" "db" {
  name                     = "${local.name}-claims-db"
  description              = "Commercial database: two servers, as the contract says"
  license_counting_type    = "Instance"
  license_count            = 2
  license_count_hard_limit = true
  depends_on               = [time_sleep.license_role]
}

# ---- the service that breaks tonight
data "archive_file" "fn" {
  for_each    = { lookup = "lookup", open-item = "open_item" }
  type        = "zip"
  source_file = "${path.module}/../app/${each.value}.py"
  output_path = "${path.module}/.build/${each.key}.zip"
}

resource "aws_cloudwatch_log_group" "fn" {
  for_each          = data.archive_file.fn
  name              = "/aws/lambda/${local.name}-${each.key}"
  retention_in_days = 3
}

resource "aws_lambda_function" "this" {
  for_each         = { lookup = "lookup.handler", open-item = "open_item.handler" }
  function_name    = "${local.name}-${each.key}"
  role             = aws_iam_role.this[each.key].arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = each.value
  filename         = data.archive_file.fn[each.key].output_path
  source_code_hash = data.archive_file.fn[each.key].output_base64sha256
  timeout          = 30
  environment { variables = { DB_HOST_PARAMETER = aws_ssm_parameter.db_host.name, NAME = local.name } }
  depends_on = [aws_cloudwatch_log_group.fn, aws_iam_role_policy.this]
}

resource "aws_ssm_parameter" "db_host" {
  name        = "/${local.name}/db-host"
  description = "Where the claims lookup finds its database"
  type        = "String"
  value       = "claims-db.halcyon.internal"
  lifecycle { ignore_changes = [value] } # tonight's mistake, and its repair, happen outside Terraform
}

resource "aws_cloudwatch_metric_alarm" "lookup" {
  alarm_name          = "${local.name}-lookup-errors"
  alarm_description   = "The claims lookup fails"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  dimensions          = { FunctionName = aws_lambda_function.this["lookup"].function_name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.ops.arn]
  ok_actions          = [aws_sns_topic.ops.arn]
}

resource "aws_sns_topic" "ops" {
  name = "${local.name}-ops"
}

resource "aws_sns_topic_policy" "ops" {
  arn = aws_sns_topic.ops.arn
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "sns:Publish", Resource = aws_sns_topic.ops.arn, Principal = { Service = ["events.amazonaws.com", "cloudwatch.amazonaws.com"] }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } },
  ] })
}
