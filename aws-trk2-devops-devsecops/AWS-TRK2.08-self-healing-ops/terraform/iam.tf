# One role per job.
locals {
  trust = { server = "ec2", lookup = "lambda", open-item = "lambda", runbook = "ssm", events = "events", pipe = "pipes", scheduler = "scheduler", config = "config" }
  log   = { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/lambda/${local.name}*" }
  items = "arn:aws:ssm:${var.region}:${local.account}:opsitem/*"
  policies = {
    lookup    = [{ Effect = "Allow", Action = "ssm:GetParameter", Resource = aws_ssm_parameter.db_host.arn }, local.log]
    open-item = [{ Effect = "Allow", Action = ["ssm:CreateOpsItem", "ssm:AddTagsToResource"], Resource = local.items }, local.log]
    runbook = [ # it can close rules in one group, put one setting back, and nothing else
      { Effect = "Allow", Action = "ec2:DescribeSecurityGroupRules", Resource = "*" },
      { Effect = "Allow", Action = "ec2:RevokeSecurityGroupIngress", Resource = [aws_security_group.production.arn, "arn:aws:ec2:${var.region}:${local.account}:security-group-rule/*"] },
      { Effect = "Allow", Action = ["ssm:CreateOpsItem", "ssm:AddTagsToResource"], Resource = local.items },
      { Effect = "Allow", Action = ["ssm:GetParameter", "ssm:GetParameters", "ssm:PutParameter"], Resource = aws_ssm_parameter.db_host.arn },
      { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = "arn:aws:lambda:${var.region}:${local.account}:function:${local.name}-lookup" },
      { Effect = "Allow", Action = "sns:Publish", Resource = aws_sns_topic.ops.arn },
    ]
    events = [
      { Effect = "Allow", Action = "ssm:StartAutomationExecution", Resource = ["${local.docs}/${local.name}-close-door:*", "arn:aws:ssm:${var.region}:${local.account}:document/${local.name}-close-door", "arn:aws:ssm:${var.region}:${local.account}:automation-execution/*"] },
      { Effect = "Allow", Action = "iam:PassRole", Resource = "arn:aws:iam::${local.account}:role/${local.name}-runbook", Condition = { StringEquals = { "iam:PassedToService" = "ssm.amazonaws.com" } } },
    ]
    pipe = [
      { Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"], Resource = aws_sqs_queue.alerts.arn },
      { Effect = "Allow", Action = "lambda:InvokeFunction", Resource = "arn:aws:lambda:${var.region}:${local.account}:function:${local.name}-open-item" },
    ]
    scheduler = [{ Effect = "Allow", Action = "lambda:InvokeFunction", Resource = "arn:aws:lambda:${var.region}:${local.account}:function:${local.name}-lookup" }]
    config = [
      { Effect = "Allow", Action = "s3:PutObject", Resource = "${aws_s3_bucket.config.arn}/AWSLogs/${local.account}/*" },
      { Effect = "Allow", Action = ["s3:GetBucketAcl", "s3:ListBucket"], Resource = aws_s3_bucket.config.arn },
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
  for_each = toset([for k in keys(local.trust) : k if k != "server"])
  name     = "only-its-job"
  role     = aws_iam_role.this[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = local.policies[each.key] })
}

resource "aws_iam_role_policy_attachment" "server" {
  role       = aws_iam_role.this["server"].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "config" {
  role       = aws_iam_role.this["config"].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
}
