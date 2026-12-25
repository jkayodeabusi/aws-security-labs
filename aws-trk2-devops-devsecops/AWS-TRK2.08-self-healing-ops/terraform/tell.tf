# ---- AWS Health: news about AWS itself, sent to the same place
resource "aws_cloudwatch_event_rule" "health" {
  name          = "${local.name}-health"
  description   = "AWS has a problem, or plans work, that touches our servers or functions"
  event_pattern = jsonencode({ source = ["aws.health"], detail-type = ["AWS Health Event"], detail = { service = ["EC2", "LAMBDA", "SSM"], eventTypeCategory = ["issue", "scheduledChange"] } })
}

resource "aws_cloudwatch_event_target" "health" {
  rule = aws_cloudwatch_event_rule.health.name
  arn  = aws_sns_topic.ops.arn
}

# ---- User Notifications: one inbox in the console, with alarms of this lab
resource "aws_notifications_notification_hub" "this" {
  notification_hub_region = var.region
}

resource "aws_notifications_notification_configuration" "ops" {
  name                 = local.name
  description          = "What the night shift needs to see"
  aggregation_duration = "SHORT"
  depends_on           = [aws_notifications_notification_hub.this]
}

resource "aws_notifications_event_rule" "alarm" {
  notification_configuration_arn = aws_notifications_notification_configuration.ops.arn
  source                         = "aws.cloudwatch"
  event_type                     = "CloudWatch Alarm State Change"
  regions                        = [var.region]
  event_pattern                  = jsonencode({ detail = { alarmName = [aws_cloudwatch_metric_alarm.lookup.alarm_name] } })
}

# ---- Slack, if you have it
resource "aws_chatbot_slack_channel_configuration" "ops" {
  count                       = var.slack_workspace_id == "" ? 0 : 1
  configuration_name          = local.name
  slack_team_id               = var.slack_workspace_id
  slack_channel_id            = var.slack_channel_id
  iam_role_arn                = aws_iam_role.this["config"].arn
  sns_topic_arns              = [aws_sns_topic.ops.arn]
  guardrail_policy_arns       = ["arn:aws:iam::aws:policy/ReadOnlyAccess"]
  user_authorization_required = true
}

# ---- AWS Ops Agent: it may read, never change
resource "aws_devopsagent_agent_space" "ops" {
  count       = var.enable_ops_agent ? 1 : 0
  name        = local.name
  description = "Halcyon night shift: reads this account, proposes, never changes"
  depends_on  = [aws_iam_role_policy_attachment.agent]
}

resource "aws_iam_role" "agent" {
  count = var.enable_ops_agent ? 1 : 0
  name  = "${local.name}-ops-agent"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "aidevops.amazonaws.com" }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } }
  ] })
}

resource "aws_iam_role_policy_attachment" "agent" {
  count      = var.enable_ops_agent ? 1 : 0
  role       = aws_iam_role.agent[0].name
  policy_arn = "arn:aws:iam::aws:policy/AIDevOpsAgentAccessPolicy"
}

# What a person may do in the agent's web app (console: AWS Ops Agent > Agent spaces > Launch via IAM).
resource "aws_iam_role" "ops_agent_web" {
  count = var.enable_ops_agent ? 1 : 0
  name  = "${local.name}-ops-agent-web"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["sts:AssumeRole", "sts:TagSession"], Principal = { Service = "aidevops.amazonaws.com" }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } }
  ] })
}

resource "aws_iam_role_policy_attachment" "ops_agent_web" {
  count      = var.enable_ops_agent ? 1 : 0
  role       = aws_iam_role.ops_agent_web[0].name
  policy_arn = "arn:aws:iam::aws:policy/AIDevOpsOperatorAppAccessPolicy"
}
