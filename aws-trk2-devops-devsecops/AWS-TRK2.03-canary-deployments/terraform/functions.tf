# Lambda: AWS CodeDeploy moves the `live` alias, 10% first, and rolls back on the alarm.
data "archive_file" "fn" {
  type        = "zip"
  output_path = "${path.module}/.build/estimate-fn.zip"
  source {
    filename = "estimate.py"
    content  = file("${path.module}/../app/estimate.py")
  }
  source {
    filename = "handler.py"
    content  = file("${path.module}/../app/handler.py")
  }
}

data "aws_ssm_parameter" "appconfig_layer" {
  name = "/aws/service/aws-appconfig/lambda-extension/arm64/latest"
}

resource "aws_iam_role" "fn" {
  name               = "${local.name}-estimate-fn"
  assume_role_policy = data.aws_iam_policy_document.assume["lambda"].json
}

resource "aws_iam_role_policy" "fn" {
  name = "logs-config-and-one-model"
  role = aws_iam_role.fn.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.fn.arn}:*" },
      { Effect = "Allow", Action = ["appconfig:StartConfigurationSession", "appconfig:GetLatestConfiguration"],
      Resource = "${aws_appconfig_application.this.arn}/environment/${aws_appconfig_environment.production.environment_id}/configuration/${aws_appconfig_configuration_profile.prompts.configuration_profile_id}" },
      { Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "arn:aws:bedrock:${var.region}::foundation-model/${var.bedrock_model_id}" }
    ]
  })
}

resource "aws_cloudwatch_log_group" "fn" {
  name              = "/aws/lambda/${local.name}-estimate"
  retention_in_days = 1
}

resource "aws_lambda_function" "estimate" {
  function_name    = "${local.name}-estimate"
  role             = aws_iam_role.fn.arn
  filename         = data.archive_file.fn.output_path
  source_code_hash = data.archive_file.fn.output_base64sha256
  handler          = "handler.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  memory_size      = 256
  timeout          = 15
  publish          = true
  layers           = [nonsensitive(data.aws_ssm_parameter.appconfig_layer.value)]
  environment {
    variables = {
      RELEASE           = "1.0.0"
      BREAK             = "0"
      APPCONFIG_APP     = aws_appconfig_application.this.name
      APPCONFIG_ENV     = aws_appconfig_environment.production.name
      APPCONFIG_PROFILE = aws_appconfig_configuration_profile.prompts.name
    }
  }
  lifecycle {
    ignore_changes = [environment, layers]
  }
  depends_on = [aws_cloudwatch_log_group.fn]
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.estimate.function_name
  function_version = aws_lambda_function.estimate.version
  lifecycle {
    ignore_changes = [function_version, routing_config] # CodeDeploy owns the alias
  }
}

resource "aws_iam_role" "codedeploy" {
  name               = "${local.name}-codedeploy"
  assume_role_policy = data.aws_iam_policy_document.assume["codedeploy"].json
}

resource "aws_iam_role_policy_attachment" "codedeploy" {
  role       = aws_iam_role.codedeploy.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSCodeDeployRoleForLambdaLimited"
}

resource "aws_codedeploy_app" "fn" {
  name             = "${local.name}-estimate-fn"
  compute_platform = "Lambda"
}

resource "aws_codedeploy_deployment_config" "canary" {
  deployment_config_name = "${local.name}-10pct-3min"
  compute_platform       = "Lambda"
  traffic_routing_config {
    type = "TimeBasedCanary"
    time_based_canary {
      percentage = 10
      interval   = 3
    }
  }
}

resource "aws_codedeploy_deployment_group" "live" {
  app_name               = aws_codedeploy_app.fn.name
  deployment_group_name  = "live"
  service_role_arn       = aws_iam_role.codedeploy.arn
  deployment_config_name = aws_codedeploy_deployment_config.canary.deployment_config_name
  deployment_style {
    deployment_type   = "BLUE_GREEN"
    deployment_option = "WITH_TRAFFIC_CONTROL"
  }
  alarm_configuration {
    enabled = true
    alarms  = [aws_cloudwatch_metric_alarm.fn.alarm_name]
  }
  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"]
  }
}

resource "aws_cloudwatch_metric_alarm" "fn" {
  alarm_name          = "${local.name}-function-errors"
  alarm_description   = "The live alias is failing customers"
  namespace           = "AWS/Lambda"
  metric_name         = "Errors"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { FunctionName = "${local.name}-estimate", Resource = "${local.name}-estimate:live" }
}
