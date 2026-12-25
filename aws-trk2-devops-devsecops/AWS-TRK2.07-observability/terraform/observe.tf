# ---- X-Ray: which requests are recorded. The rate is the bill, so lab.py can turn it down and show what you lose.
resource "aws_xray_sampling_rule" "assistant" {
  rule_name      = local.name
  priority       = 100
  version        = 1
  service_name   = "${local.name}*"
  service_type   = "*"
  host           = "*"
  http_method    = "POST"
  url_path       = "*"
  resource_arn   = "*"
  reservoir_size = 0
  fixed_rate     = 1
  lifecycle { ignore_changes = [fixed_rate] }
}

resource "aws_xray_group" "slow" {
  group_name        = "${local.name}-slow"
  filter_expression = "service(\"${local.name}-api/live\") AND responsetime > ${var.promise_seconds}"
}

# ---- Synthetics: a customer that never sleeps
data "archive_file" "canary" {
  type        = "zip"
  source_dir  = "${path.module}/../canary"
  output_path = "${path.module}/.build/canary.zip"
}

resource "aws_synthetics_canary" "ask" {
  name                 = "${local.name}-ask"
  artifact_s3_location = "s3://${aws_s3_bucket.data.id}/canary/"
  execution_role_arn   = aws_iam_role.this["canary"].arn
  handler              = "canary.handler"
  runtime_version      = "syn-python-selenium-14.0"
  zip_file             = data.archive_file.canary.output_path
  start_canary         = true
  delete_lambda        = true
  schedule { expression = "rate(2 minutes)" }
  run_config {
    timeout_in_seconds    = 60
    environment_variables = { URL = aws_api_gateway_stage.live.invoke_url, LIMIT = tostring(var.promise_seconds) }
  }
  success_retention_period = 1
  failure_retention_period = 1
  depends_on               = [aws_iam_role_policy.this, aws_ecs_service.this]
}

resource "aws_cloudwatch_metric_alarm" "canary" {
  alarm_name          = "${local.name}-promise-broken"
  alarm_description   = "The canary got no right answer within ${var.promise_seconds} seconds, twice in a row"
  namespace           = "CloudWatchSynthetics"
  metric_name         = "SuccessPercent"
  dimensions          = { CanaryName = aws_synthetics_canary.ask.name }
  statistic           = "Average"
  period              = 120
  evaluation_periods  = 2
  comparison_operator = "LessThanThreshold"
  threshold           = 100
  treat_missing_data  = "notBreaching"
}

# ---- RUM: what a real browser felt
resource "aws_cognito_identity_pool" "rum" {
  identity_pool_name               = "${local.name}-rum"
  allow_unauthenticated_identities = true # visitors aren't signed in; their role may do one thing
}

resource "aws_iam_role" "rum" {
  name = "${local.name}-rum"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{
    Effect    = "Allow", Action = "sts:AssumeRoleWithWebIdentity", Principal = { Federated = "cognito-identity.amazonaws.com" }
    Condition = { StringEquals = { "cognito-identity.amazonaws.com:aud" = aws_cognito_identity_pool.rum.id }, "ForAnyValue:StringLike" = { "cognito-identity.amazonaws.com:amr" = "unauthenticated" } }
  }] })
}

resource "aws_iam_role_policy" "rum" {
  name = "send-events-to-one-monitor"
  role = aws_iam_role.rum.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "rum:PutRumEvents", Resource = "arn:aws:rum:${var.region}:${local.account}:appmonitor/${local.name}" }
  ] })
}

resource "aws_cognito_identity_pool_roles_attachment" "rum" {
  identity_pool_id = aws_cognito_identity_pool.rum.id
  roles            = { unauthenticated = aws_iam_role.rum.arn }
}

resource "aws_rum_app_monitor" "this" {
  name   = local.name
  domain = "${aws_api_gateway_rest_api.this.id}.execute-api.${var.region}.amazonaws.com"
  app_monitor_configuration {
    allow_cookies       = true
    enable_xray         = true
    session_sample_rate = 1
    telemetries         = ["performance", "errors", "http"]
    identity_pool_id    = aws_cognito_identity_pool.rum.id
    guest_role_arn      = aws_iam_role.rum.arn
  }
}

# ---- Prometheus: the model server's own numbers
resource "aws_prometheus_workspace" "this" {
  alias = local.name
}

# ---- Grafana, behind a gate
resource "aws_iam_role" "grafana" {
  count = var.enable_managed_grafana ? 1 : 0
  name  = "${local.name}-grafana"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "grafana.amazonaws.com" }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } }
  ] })
}

resource "aws_iam_role_policy" "grafana" {
  count = var.enable_managed_grafana ? 1 : 0
  name  = "read-metrics-and-traces"
  role  = aws_iam_role.grafana[0].id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["aps:ListWorkspaces"], Resource = "*" },
    { Effect = "Allow", Action = ["aps:DescribeWorkspace", "aps:QueryMetrics", "aps:GetLabels", "aps:GetSeries", "aps:GetMetricMetadata"], Resource = aws_prometheus_workspace.this.arn },
    { Effect = "Allow", Action = ["cloudwatch:GetMetricData", "cloudwatch:ListMetrics", "xray:BatchGetTraces", "xray:GetTraceSummaries", "xray:GetServiceGraph"], Resource = "*" },
  ] })
}

resource "aws_grafana_workspace" "this" {
  count                    = var.enable_managed_grafana ? 1 : 0
  name                     = local.name
  account_access_type      = "CURRENT_ACCOUNT"
  authentication_providers = ["AWS_SSO"]
  permission_type          = "CUSTOMER_MANAGED"
  data_sources             = ["PROMETHEUS", "CLOUDWATCH", "XRAY"]
  role_arn                 = aws_iam_role.grafana[0].arn
}
