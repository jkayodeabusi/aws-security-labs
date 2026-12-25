# One role per job.
locals {
  trust = { execution = "ecs-tasks", task = "ecs-tasks", retrieval = "lambda", tool = "lambda", build = "codebuild", canary = "lambda" }
  xray  = { Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords", "xray:GetSamplingRules", "xray:GetSamplingTargets"], Resource = "*" }
  repos = [for r in aws_ecr_repository.this : r.arn]
  fnlog = { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/lambda/${local.name}*" }
  policies = {
    execution = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"], Resource = local.repos },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.app.arn}:*" },
    ]
    task = [
      { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = "arn:aws:lambda:${var.region}:${local.account}:function:${local.name}-*" },
      { Effect = "Allow", Action = "aps:RemoteWrite", Resource = aws_prometheus_workspace.this.arn },
      { Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams", "logs:DescribeLogGroups", "logs:PutRetentionPolicy"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/application-signals/*" },
      { Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*", Condition = { StringEquals = { "cloudwatch:namespace" = ["ApplicationSignals", "CWAgent"] } } },
      local.xray,
    ]
    retrieval = [
      { Effect = "Allow", Action = "dynamodb:Query", Resource = aws_dynamodb_table.this.arn },
      { Effect = "Allow", Action = "ssm:GetParameter", Resource = aws_ssm_parameter.fault.arn },
      local.fnlog, local.xray,
    ]
    tool = [{ Effect = "Allow", Action = "dynamodb:GetItem", Resource = aws_dynamodb_table.this.arn }, local.fnlog, local.xray]
    build = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"], Resource = local.repos },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "${aws_s3_bucket.data.arn}/build/*" },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
    ]
    canary = [
      { Effect = "Allow", Action = ["s3:PutObject", "s3:GetObject"], Resource = "${aws_s3_bucket.data.arn}/canary/*" },
      { Effect = "Allow", Action = ["s3:GetBucketLocation"], Resource = aws_s3_bucket.data.arn },
      { Effect = "Allow", Action = "s3:ListAllMyBuckets", Resource = "*" },
      { Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*", Condition = { StringEquals = { "cloudwatch:namespace" = "CloudWatchSynthetics" } } },
      { Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/lambda/cwsyn-*" },
    ]
  }
}

resource "aws_iam_role" "this" {
  for_each = local.trust
  name     = "${local.name}-${each.key}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "${each.value}.amazonaws.com" } }
  ] })
}

resource "aws_iam_role_policy" "this" {
  for_each = local.trust
  name     = "only-its-job"
  role     = aws_iam_role.this[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = local.policies[each.key] })
}

# ---- AWS Ops Agent (formerly DevOps Agent): it may read, never change
resource "aws_iam_role" "investigator" {
  count = var.enable_ops_agent ? 1 : 0
  name  = "${local.name}-investigator"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "aidevops.amazonaws.com" }, Condition = { StringEquals = { "aws:SourceAccount" = local.account } } }
  ] })
}

resource "aws_iam_role_policy_attachment" "investigator" {
  count      = var.enable_ops_agent ? 1 : 0
  role       = aws_iam_role.investigator[0].name
  policy_arn = "arn:aws:iam::aws:policy/AIDevOpsAgentAccessPolicy"
}

resource "aws_devopsagent_agent_space" "this" {
  count       = var.enable_ops_agent ? 1 : 0
  name        = local.name
  description = "Finds out why the claims assistant is slow. Reads this account, changes nothing."
  depends_on  = [aws_iam_role_policy_attachment.investigator]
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
