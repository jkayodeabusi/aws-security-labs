# ---- Who gets told: one topic. The queue keeps the messages, so that lab.py can show them.
resource "aws_sns_topic" "money" {
  name = "${local.name}-money"
}

resource "aws_sns_topic_policy" "money" {
  arn = aws_sns_topic.money.arn
  policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect    = "Allow", Principal = { Service = ["budgets.amazonaws.com", "costalerts.amazonaws.com", "cloudwatch.amazonaws.com"] }, Action = "SNS:Publish", Resource = aws_sns_topic.money.arn
    Condition = { StringEquals = { "aws:SourceAccount" = local.account } }
  }] })
}

resource "aws_sqs_queue" "money" {
  name                      = "${local.name}-money"
  message_retention_seconds = 86400
}

resource "aws_sqs_queue_policy" "money" {
  queue_url = aws_sqs_queue.money.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect    = "Allow", Principal = { Service = "sns.amazonaws.com" }, Action = "sqs:SendMessage", Resource = aws_sqs_queue.money.arn
    Condition = { ArnEquals = { "aws:SourceArn" = aws_sns_topic.money.arn } }
  }] })
}

resource "aws_sns_topic_subscription" "money" {
  topic_arn            = aws_sns_topic.money.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.money.arn
  raw_message_delivery = true
}

# ---- Budgets: a number that somebody signed. Actual spend at 80% and 100%, and a forecast that warns before the month is over.
resource "aws_budgets_budget" "platform" {
  name         = "${local.name}-platform"
  budget_type  = "COST"
  limit_amount = var.monthly_budget
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  dynamic "notification" {
    for_each = { 80 = "ACTUAL", 100 = "ACTUAL", 101 = "FORECASTED" }
    content {
      comparison_operator       = "GREATER_THAN"
      threshold                 = notification.key == "101" ? 100 : tonumber(notification.key)
      threshold_type            = "PERCENTAGE"
      notification_type         = notification.value
      subscriber_sns_topic_arns = [aws_sns_topic.money.arn]
    }
  }
  depends_on = [aws_sns_topic_policy.money]
}

resource "aws_budgets_budget" "ai" {
  name         = "${local.name}-ai"
  budget_type  = "COST"
  limit_amount = 2
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  cost_filter {
    name   = "Service"
    values = ["Amazon Bedrock", "Amazon SageMaker"]
  }
  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 80
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [aws_sns_topic.money.arn]
  }
  depends_on = [aws_sns_topic_policy.money]
}

# ---- Anomaly detection: nobody sets a number here. It learns what's normal for each part of the platform.
resource "aws_ce_cost_category" "platform" {
  name         = "${local.name}-part"
  rule_version = "CostCategoryExpression.v1"
  # The CFO doesn't buy "EC2-Other". These are the parts of the platform, in the CFO's words. The first rule that fits wins.
  dynamic "rule" {
    for_each = local.parts
    content {
      value = rule.value.part
      rule {
        dimension {
          key           = "SERVICE_CODE"
          values        = rule.value.services
          match_options = ["EQUALS"]
        }
      }
    }
  }
  default_value = "Everything else"
}

locals {
  parts = jsondecode(file("${path.module}/../cost/parts.json"))
}

resource "aws_ce_anomaly_monitor" "parts" {
  name         = "${local.name}-parts"
  monitor_type = "CUSTOM"
  monitor_specification = jsonencode({
    And            = null, Or = null, Not = null, Dimensions = null, Tags = null
    CostCategories = { Key = aws_ce_cost_category.platform.name, Values = [local.parts[0].part], MatchOptions = null }
  })
}

resource "aws_ce_anomaly_subscription" "money" {
  name             = "${local.name}-money"
  frequency        = "IMMEDIATE"
  monitor_arn_list = [aws_ce_anomaly_monitor.parts.arn]
  subscriber {
    type    = "SNS"
    address = aws_sns_topic.money.arn
  }
  threshold_expression {
    dimension {
      key           = "ANOMALY_TOTAL_IMPACT_ABSOLUTE"
      match_options = ["GREATER_THAN_OR_EQUAL"]
      values        = ["5"]
    }
  }
  depends_on = [aws_sns_topic_policy.money]
}

# ---- Tokens per team: each team calls the model through its own profile, and the profile's tags land on the bill.
resource "aws_bedrock_inference_profile" "team" {
  for_each    = toset(["claims", "documents"])
  name        = "${local.name}-${each.key}"
  description = "The way to the model for ${each.key}"
  model_source { copy_from = "arn:${data.aws_partition.this.partition}:bedrock:us-east-1:${local.account}:inference-profile/us.amazon.nova-lite-v1:0" }
  tags = { Team = each.key }
}

# ---- A quota is a limit too. Know before you hit it.
resource "aws_cloudwatch_metric_alarm" "fargate_quota" {
  alarm_name          = "${local.name}-fargate-quota"
  alarm_description   = "Fargate uses more than 80% of its vCPU quota"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  threshold           = 80
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.money.arn]
  metric_query {
    id          = "share"
    expression  = "(used / SERVICE_QUOTA(used)) * 100"
    label       = "Share of the quota in use"
    return_data = true
  }
  metric_query {
    id = "used"
    metric {
      namespace   = "AWS/Usage"
      metric_name = "ResourceCount"
      period      = 300
      stat        = "Maximum"
      dimensions  = { Service = "Fargate", Type = "Resource", Resource = "vCPU", Class = "Standard/OnDemand" }
    }
  }
}

# ---- Account-wide switches, behind a gate. No charge.
resource "aws_computeoptimizer_enrollment_status" "this" {
  count  = var.enable_account_settings ? 1 : 0
  status = "Active"
}

resource "aws_costoptimizationhub_enrollment_status" "this" {
  count = var.enable_account_settings ? 1 : 0
}

resource "aws_ce_cost_allocation_tag" "this" {
  for_each = var.enable_account_settings ? var.active_tags : []
  tag_key  = each.key
  status   = "Active"
}
