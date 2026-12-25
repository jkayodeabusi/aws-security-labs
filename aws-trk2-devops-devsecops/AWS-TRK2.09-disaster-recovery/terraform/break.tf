# ---- Breaking things on purpose, with a leash
resource "aws_iam_role" "fis" {
  name               = "${local.name}-fis"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "fis.amazonaws.com" }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } }] })
}

resource "aws_iam_role_policy_attachment" "fis" {
  role       = aws_iam_role.fis.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSFaultInjectionSimulatorNetworkAccess"
}

resource "aws_iam_role_policy" "fis" {
  name = "only-the-lab"
  role = aws_iam_role.fis.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "ec2:TerminateInstances", Resource = "arn:aws:ec2:${var.primary}:${local.account}:instance/*", Condition = { StringEquals = { "aws:ResourceTag/GameDay" = "${local.name}-main" } } },
    { Effect = "Allow", Action = ["ec2:DescribeInstances", "autoscaling:DescribeAutoScalingGroups", "tag:GetResources", "dynamodb:DescribeTable", "dynamodb:DescribeGlobalTable"], Resource = "*" },
    { Effect = "Allow", Action = "ec2:InjectApiError", Resource = "*", Condition = { "ForAllValues:StringEquals" = { "ec2:FisActionId" = "aws:ec2:asg-insufficient-instance-capacity-error", "ec2:FisTargetArns" = module.primary.asg_arn } } },
    { Effect = "Allow", Action = ["dynamodb:PutResourcePolicy", "dynamodb:GetResourcePolicy", "dynamodb:DeleteResourcePolicy"], Resource = "${aws_dynamodb_table.claims.arn}*" },
  ] })
}

# The red button. If this alarm goes on, every running experiment stops: lab.py stop
resource "aws_cloudwatch_metric_alarm" "stop" {
  alarm_name          = "${local.name}-red-button"
  alarm_description   = "Someone pressed stop"
  namespace           = "Halcyon/GameDay"
  metric_name         = "Stop"
  statistic           = "Maximum"
  period              = 10
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
}

resource "aws_cloudwatch_log_group" "fis" {
  name              = "/${local.name}/fis"
  retention_in_days = 3
}

locals {
  experiments = {
    zone = {
      text    = "One zone can't reach the database. The servers still look healthy."
      targets = { subnet = { type = "aws:ec2:subnet", arns = [module.primary.subnet_arns[0]], tags = {}, parameters = {} } }
      actions = { cut-off = { id = "aws:network:disrupt-connectivity", target = ["Subnets", "subnet"], parameters = { duration = "PT6M", scope = "dynamodb" } } }
    }
    region = {
      text = "Every server in the main Region is gone, and AWS has no new ones to give"
      targets = {
        servers = { type = "aws:ec2:instance", arns = [], tags = { GameDay = "${local.name}-main" }, parameters = {} }
        group   = { type = "aws:ec2:autoscaling-group", arns = [module.primary.asg_arn], tags = {}, parameters = {} }
      }
      actions = {
        no-new-servers = { id = "aws:ec2:asg-insufficient-instance-capacity-error", target = ["AutoScalingGroups", "group"], parameters = { duration = "PT20M", availabilityZoneIdentifiers = join(",", module.primary.zones_used), percentage = "100" } }
        kill-servers   = { id = "aws:ec2:terminate-instances", target = ["Instances", "servers"], parameters = {} }
      }
    }
    copy = {
      text    = "The copy to the other Region stops. Nobody notices."
      targets = { table = { type = "aws:dynamodb:global-table", arns = [aws_dynamodb_table.claims.arn], tags = {}, parameters = {} } }
      actions = { pause = { id = "aws:dynamodb:global-table-pause-replication", target = ["Tables", "table"], parameters = { duration = "PT5M" } } }
    }
  }
}

resource "aws_fis_experiment_template" "this" {
  for_each    = local.experiments
  description = each.value.text
  role_arn    = aws_iam_role.fis.arn
  stop_condition {
    source = "aws:cloudwatch:alarm"
    value  = aws_cloudwatch_metric_alarm.stop.arn
  }
  dynamic "target" {
    for_each = each.value.targets
    content {
      name           = target.key
      resource_type  = target.value.type
      resource_arns  = length(target.value.arns) > 0 ? target.value.arns : null
      selection_mode = "ALL"
      dynamic "resource_tag" {
        for_each = target.value.tags
        content {
          key   = resource_tag.key
          value = resource_tag.value
        }
      }
    }
  }
  dynamic "action" {
    for_each = each.value.actions
    content {
      name      = action.key
      action_id = action.value.id
      target {
        key   = action.value.target[0]
        value = action.value.target[1]
      }
      dynamic "parameter" {
        for_each = action.value.parameters
        content {
          key   = parameter.key
          value = parameter.value
        }
      }
    }
  }
  tags       = { Name = "${local.name}-${each.key}" }
  depends_on = [aws_iam_role_policy.fis, aws_iam_role_policy_attachment.fis]
}
