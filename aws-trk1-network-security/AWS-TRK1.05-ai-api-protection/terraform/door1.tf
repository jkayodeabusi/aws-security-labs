# ---------------------------------------------------------------------------
# Door 1 · the public inference API: CloudFront (Shield Standard is automatic) + WAF in front of
# API Gateway, an origin check so nobody can skip the edge, and a spend circuit breaker after the model.
# ---------------------------------------------------------------------------
data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}

resource "random_id" "suffix" { byte_length = 3 }
resource "random_password" "origin_secret" {
  length  = 40
  special = false
}
resource "random_password" "customer_key" {
  for_each = toset(["customer-acme", "customer-bot"])
  length   = 32
  special  = false
}

locals {
  name    = "obttivityai-trk105"
  account = data.aws_caller_identity.me.account_id
  part    = data.aws_partition.p.partition
  suffix  = random_id.suffix.hex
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

# ---------------------------------------------------------------- inference
resource "aws_iam_role" "inference" {
  name               = "${local.name}-inference"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "inference_logs" {
  role       = aws_iam_role.inference.name
  policy_arn = "arn:${local.part}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "inference" {
  role = aws_iam_role.inference.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "Model", Effect = "Allow", Action = ["bedrock:InvokeModel"]
      Resource = ["arn:${local.part}:bedrock:*::foundation-model/*", "arn:${local.part}:bedrock:*:${local.account}:inference-profile/*"]
    }]
  })
}

data "archive_file" "inference" {
  type        = "zip"
  source_file = "${path.module}/../app/inference.py"
  output_path = "${path.module}/.build/inference.zip"
}

resource "aws_cloudwatch_log_group" "inference" {
  name              = "/aws/lambda/${local.name}-inference"
  retention_in_days = 7
}

resource "aws_lambda_function" "inference" {
  function_name    = "${local.name}-inference"
  role             = aws_iam_role.inference.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "inference.handler"
  filename         = data.archive_file.inference.output_path
  source_code_hash = data.archive_file.inference.output_base64sha256
  timeout          = 30
  memory_size      = 256
  environment {
    variables = { MODEL_ID = var.model_id, METRIC_NAMESPACE = "ObttivityAI" }
  }
  depends_on = [aws_iam_role_policy_attachment.inference_logs, aws_cloudwatch_log_group.inference]
}

# ---------------------------------------------------------------- the API (regional)
resource "aws_api_gateway_rest_api" "api" {
  name = "${local.name}-api"
  endpoint_configuration { types = ["REGIONAL"] }
}

resource "aws_api_gateway_resource" "inference" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  parent_id   = aws_api_gateway_rest_api.api.root_resource_id
  path_part   = "inference"
}

resource "aws_api_gateway_method" "inference" {
  rest_api_id      = aws_api_gateway_rest_api.api.id
  resource_id      = aws_api_gateway_resource.inference.id
  http_method      = "POST"
  authorization    = "NONE"
  api_key_required = true
}

resource "aws_api_gateway_integration" "inference" {
  rest_api_id             = aws_api_gateway_rest_api.api.id
  resource_id             = aws_api_gateway_resource.inference.id
  http_method             = aws_api_gateway_method.inference.http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.inference.invoke_arn
}

resource "aws_lambda_permission" "api" {
  statement_id  = "AllowAPI"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.inference.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.api.execution_arn}/*/*"
}

resource "aws_api_gateway_deployment" "api" {
  rest_api_id = aws_api_gateway_rest_api.api.id
  triggers    = { redeploy = sha1(jsonencode([aws_api_gateway_integration.inference, aws_api_gateway_method.inference])) }
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.api.id
  deployment_id = aws_api_gateway_deployment.api.id
  stage_name    = "prod"
}

resource "aws_api_gateway_api_key" "customer" {
  for_each = random_password.customer_key
  name     = "${local.name}-${each.key}"
  value    = each.value.result
}

resource "aws_api_gateway_usage_plan" "customers" {
  name = "${local.name}-customers"
  api_stages {
    api_id = aws_api_gateway_rest_api.api.id
    stage  = aws_api_gateway_stage.prod.stage_name
  }
  throttle_settings {
    rate_limit  = 50
    burst_limit = 100
  }
  lifecycle { ignore_changes = [throttle_settings] } # the circuit breaker owns this once it trips
}

resource "aws_api_gateway_usage_plan_key" "customer" {
  for_each      = aws_api_gateway_api_key.customer
  key_id        = each.value.id
  key_type      = "API_KEY"
  usage_plan_id = aws_api_gateway_usage_plan.customers.id
}

# ---------------------------------------------------------------- origin check: no side door
# A regional web ACL on the API stage blocks every request that lacks CloudFront's secret header.
resource "aws_wafv2_web_acl" "origin" {
  name  = "${local.name}-origin-check"
  scope = "REGIONAL"
  default_action {
    block {}
  }
  rule {
    name     = "came-through-cloudfront"
    priority = 0
    action {
      allow {}
    }
    statement {
      byte_match_statement {
        search_string         = random_password.origin_secret.result
        positional_constraint = "EXACTLY"
        field_to_match {
          single_header { name = "x-origin-verify" }
        }
        text_transformation {
          priority = 0
          type     = "NONE"
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "came-through-cloudfront"
      sampled_requests_enabled   = true
    }
  }
  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-origin-check"
    sampled_requests_enabled   = true
  }
}

resource "aws_wafv2_web_acl_association" "api" {
  resource_arn = aws_api_gateway_stage.prod.arn
  web_acl_arn  = aws_wafv2_web_acl.origin.arn
}

# ---------------------------------------------------------------- the edge web ACL
resource "aws_wafv2_web_acl" "edge" {
  name  = "${local.name}-edge"
  scope = "CLOUDFRONT"
  default_action {
    allow {}
  }

  rule {
    name     = "rate-per-ip"
    priority = 0
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit                 = var.rate_limit_per_ip
        evaluation_window_sec = 60
        aggregate_key_type    = "IP"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-per-ip"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "rate-per-api-key"
    priority = 1
    action {
      block {}
    }
    statement {
      rate_based_statement {
        limit                 = var.rate_limit_per_key
        evaluation_window_sec = 60
        aggregate_key_type    = "CUSTOM_KEYS"
        custom_key {
          header {
            name = "x-api-key"
            text_transformation {
              priority = 0
              type     = "NONE"
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "rate-per-api-key"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "known-bad-inputs"
    priority = 2
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "known-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "core-rules"
    priority = 3
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesCommonRuleSet"
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "core-rules"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "bot-control"
    priority = 4
    override_action {
      none {}
    }
    statement {
      managed_rule_group_statement {
        vendor_name = "AWS"
        name        = "AWSManagedRulesBotControlRuleSet"
        managed_rule_group_configs {
          aws_managed_rules_bot_control_rule_set { inspection_level = "COMMON" }
        }
        # On an API your paying customers ARE HTTP libraries, often in data centres: count these, don't block.
        dynamic "rule_action_override" {
          for_each = toset(["CategoryHttpLibrary", "SignalNonBrowserUserAgent", "SignalKnownBotDataCenter"])
          content {
            name = rule_action_override.value
            action_to_use {
              count {}
            }
          }
        }
      }
    }
    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "bot-control"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-edge"
    sampled_requests_enabled   = true
  }
}

# ---------------------------------------------------------------- CloudFront: the only front door
data "aws_cloudfront_cache_policy" "disabled" { name = "Managed-CachingDisabled" }
data "aws_cloudfront_origin_request_policy" "all_but_host" { name = "Managed-AllViewerExceptHostHeader" }

resource "aws_cloudfront_distribution" "api" {
  enabled     = true
  comment     = "ObttivityAI inference API (lab)"
  price_class = "PriceClass_100"
  web_acl_id  = aws_wafv2_web_acl.edge.arn

  origin {
    origin_id   = "api"
    domain_name = "${aws_api_gateway_rest_api.api.id}.execute-api.us-east-1.amazonaws.com"
    origin_path = "/prod"
    custom_header {
      name  = "x-origin-verify"
      value = random_password.origin_secret.result
    }
    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
    }
  }

  default_cache_behavior {
    target_origin_id         = "api"
    viewer_protocol_policy   = "https-only"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_but_host.id
  }

  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true }
}

# ---------------------------------------------------------------- WAF logs -> Firehose -> S3 (for the AI teammate)
resource "aws_s3_bucket" "logs" {
  bucket        = "${local.name}-security-logs-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_iam_role" "firehose" {
  name = "${local.name}-waf-logs"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "firehose.amazonaws.com" }, Action = "sts:AssumeRole",
    Condition = { StringEquals = { "sts:ExternalId" = local.account } } }]
  })
}

resource "aws_iam_role_policy" "firehose" {
  role = aws_iam_role.firehose.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["s3:PutObject", "s3:GetBucketLocation", "s3:ListBucket", "s3:AbortMultipartUpload"],
    Resource = [aws_s3_bucket.logs.arn, "${aws_s3_bucket.logs.arn}/*"] }]
  })
}

resource "aws_kinesis_firehose_delivery_stream" "waf" {
  name        = "aws-waf-logs-${local.name}" # WAF only logs to streams whose name starts with aws-waf-logs-
  destination = "extended_s3"
  extended_s3_configuration {
    role_arn           = aws_iam_role.firehose.arn
    bucket_arn         = aws_s3_bucket.logs.arn
    prefix             = "waf/"
    buffering_interval = 60
    buffering_size     = 1
  }
}

resource "aws_wafv2_web_acl_logging_configuration" "edge" {
  resource_arn            = aws_wafv2_web_acl.edge.arn
  log_destination_configs = [aws_kinesis_firehose_delivery_stream.waf.arn]
}

# ---------------------------------------------------------------- the spend circuit breaker
resource "aws_sns_topic" "spend" {
  name = "${local.name}-spend"
}

resource "aws_cloudwatch_metric_alarm" "spend" {
  alarm_name          = "${local.name}-inference-spend"
  alarm_description   = "Estimated inference spend in 5 minutes is over the CFO's threshold"
  namespace           = "ObttivityAI"
  metric_name         = "EstimatedCostUSD"
  dimensions          = { Function = aws_lambda_function.inference.function_name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 1
  threshold           = var.spend_alarm_usd_per_5min / 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.spend.arn]
}

resource "aws_iam_role" "breaker" {
  name               = "${local.name}-breaker"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "breaker_logs" {
  role       = aws_iam_role.breaker.name
  policy_arn = "arn:${local.part}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "breaker" {
  role = aws_iam_role.breaker.id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = ["apigateway:PATCH", "apigateway:GET"], Resource = "arn:${local.part}:apigateway:us-east-1::/usageplans/${aws_api_gateway_usage_plan.customers.id}" }]
  })
}

data "archive_file" "breaker" {
  type        = "zip"
  source_file = "${path.module}/../app/breaker.py"
  output_path = "${path.module}/.build/breaker.zip"
}

resource "aws_cloudwatch_log_group" "breaker" {
  name              = "/aws/lambda/${local.name}-breaker"
  retention_in_days = 7
}

resource "aws_lambda_function" "breaker" {
  function_name    = "${local.name}-breaker"
  role             = aws_iam_role.breaker.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "breaker.handler"
  filename         = data.archive_file.breaker.output_path
  source_code_hash = data.archive_file.breaker.output_base64sha256
  timeout          = 15
  environment {
    variables = { USAGE_PLAN_ID = aws_api_gateway_usage_plan.customers.id, FLOOR_RPS = tostring(var.breaker_floor) }
  }
  depends_on = [aws_iam_role_policy_attachment.breaker_logs, aws_cloudwatch_log_group.breaker]
}

resource "aws_lambda_permission" "sns" {
  statement_id  = "AllowSNS"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.breaker.function_name
  principal     = "sns.amazonaws.com"
  source_arn    = aws_sns_topic.spend.arn
}

resource "aws_sns_topic_subscription" "breaker" {
  topic_arn = aws_sns_topic.spend.arn
  protocol  = "lambda"
  endpoint  = aws_lambda_function.breaker.arn
}

# ---------------------------------------------------------------- a paying customer, calling from AWS (a different IP from the bots)
data "archive_file" "customer" {
  type        = "zip"
  source_file = "${path.module}/../app/customer.py"
  output_path = "${path.module}/.build/customer.zip"
}

resource "aws_iam_role" "customer" {
  name               = "${local.name}-customer-probe"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "customer_logs" {
  role       = aws_iam_role.customer.name
  policy_arn = "arn:${local.part}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_lambda_function" "customer" {
  function_name    = "${local.name}-customer-probe"
  role             = aws_iam_role.customer.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "customer.handler"
  filename         = data.archive_file.customer.output_path
  source_code_hash = data.archive_file.customer.output_base64sha256
  timeout          = 300
  environment {
    variables = {
      URL = "https://${aws_cloudfront_distribution.api.domain_name}/inference"
      KEY = random_password.customer_key["customer-acme"].result
    }
  }
  depends_on = [aws_iam_role_policy_attachment.customer_logs]
}
