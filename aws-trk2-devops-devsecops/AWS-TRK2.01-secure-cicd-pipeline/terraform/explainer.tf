data "archive_file" "explainer" {
  count       = var.enable_build_explainer ? 1 : 0
  type        = "zip"
  source_file = "${path.module}/../explainer/explain_build.py"
  output_path = "${path.module}/.build/explainer.zip"
}

resource "aws_cloudwatch_log_group" "explainer" {
  count             = var.enable_build_explainer ? 1 : 0
  provider          = aws.tooling
  name              = "/aws/lambda/${var.name}-build-explainer"
  retention_in_days = 7
}

resource "aws_iam_role" "explainer" {
  count    = var.enable_build_explainer ? 1 : 0
  provider = aws.tooling
  name     = "${var.name}-build-explainer"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "explainer" {
  count    = var.enable_build_explainer ? 1 : 0
  provider = aws.tooling
  name     = "explain"
  role     = aws_iam_role.explainer[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.explainer[0].arn}:*" },
      { Effect = "Allow", Action = "logs:GetLogEvents", Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
      { Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "*" },
    ]
  })
}

resource "aws_lambda_function" "explainer" {
  count            = var.enable_build_explainer ? 1 : 0
  provider         = aws.tooling
  function_name    = "${var.name}-build-explainer"
  role             = aws_iam_role.explainer[0].arn
  runtime          = "python3.12"
  handler          = "explain_build.handler"
  filename         = data.archive_file.explainer[0].output_path
  source_code_hash = data.archive_file.explainer[0].output_base64sha256
  timeout          = 60
  environment { variables = { MODEL_ID = var.explainer_model_id } }
  depends_on = [aws_cloudwatch_log_group.explainer]
}

resource "aws_cloudwatch_event_rule" "build_failed" {
  count    = var.enable_build_explainer ? 1 : 0
  provider = aws.tooling
  name     = "${var.name}-build-failed"
  event_pattern = jsonencode({
    source      = ["aws.codebuild"]
    detail-type = ["CodeBuild Build State Change"]
    detail      = { build-status = ["FAILED"], project-name = [aws_codebuild_project.build.name] }
  })
}

resource "aws_cloudwatch_event_target" "build_failed" {
  count    = var.enable_build_explainer ? 1 : 0
  provider = aws.tooling
  rule     = aws_cloudwatch_event_rule.build_failed[0].name
  arn      = aws_lambda_function.explainer[0].arn
}

resource "aws_lambda_permission" "events" {
  count         = var.enable_build_explainer ? 1 : 0
  provider      = aws.tooling
  statement_id  = "events"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.explainer[0].function_name
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.build_failed[0].arn
}
