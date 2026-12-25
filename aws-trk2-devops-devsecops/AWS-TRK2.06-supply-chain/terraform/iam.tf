# One role per job. Only "build" may sign.
locals {
  roles = {
    gate     = "codebuild"
    build    = "codebuild"
    pipeline = "codepipeline"
    summary  = "lambda"
  }
  logs      = { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/*/${local.name}*" }
  artifacts = { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"], Resource = "${aws_s3_bucket.chain.arn}/*" }
  packages = [
    { Effect = "Allow", Action = ["codeartifact:GetAuthorizationToken", "codeartifact:GetRepositoryEndpoint", "codeartifact:ReadFromRepository"], Resource = [aws_codeartifact_domain.this.arn, aws_codeartifact_repository.halcyon.arn] },
    { Effect = "Allow", Action = "sts:GetServiceBearerToken", Resource = "*", Condition = { StringEquals = { "sts:AWSServiceName" = "codeartifact.amazonaws.com" } } },
  ]
  models = [{ Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "arn:aws:bedrock:${var.region}::foundation-model/${var.bedrock_model_id}" }]
  build_policy = concat([local.logs, local.artifacts,
    { Effect = "Allow", Action = "signer:SignPayload", Resource = aws_signer_signing_profile.images.arn }, # ECR signs with the identity that pushes
    { Effect = "Allow", Action = ["signer:StartSigningJob"], Resource = aws_signer_signing_profile.functions.arn },
    { Effect = "Allow", Action = ["signer:DescribeSigningJob"], Resource = "*" },
    { Effect = "Allow", Action = ["s3:ListBucket", "s3:GetBucketVersioning"], Resource = aws_s3_bucket.chain.arn },
    { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:DescribeImageSigningStatus"], Resource = [for r in aws_ecr_repository.this : r.arn] },
    { Effect = "Allow", Action = ["lambda:UpdateFunctionCode", "lambda:GetFunction", "lambda:GetFunctionConfiguration"], Resource = aws_lambda_function.summary.arn },
    { Effect = "Allow", Action = "lambda:GetCodeSigningConfig", Resource = aws_lambda_code_signing_config.enforce.arn }, # Lambda checks the rule with the caller's rights
  ], local.packages)
  policies = {
    gate = concat([local.logs, local.artifacts,
      { Effect = "Allow", Action = ["inspector-scan:ScanSbom", "access-analyzer:CheckAccessNotGranted"], Resource = "*" },
    ], local.packages, local.models)
    pipeline = [
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"], Resource = "${aws_s3_bucket.chain.arn}/*" },
      { Effect = "Allow", Action = ["s3:GetBucketVersioning", "s3:ListBucket"], Resource = aws_s3_bucket.chain.arn },
      { Effect = "Allow", Action = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"], Resource = [for p in ["gate", "build"] : "arn:aws:codebuild:${var.region}:${local.account}:project/${local.name}-${p}"] },
    ]
    summary = concat([local.logs, { Effect = "Allow", Action = "secretsmanager:GetSecretValue", Resource = aws_secretsmanager_secret.partner.arn }], local.models)
  }
}

data "aws_iam_policy_document" "assume" {
  for_each = toset(["lambda", "ec2", "codebuild", "codepipeline", "eks"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  for_each           = local.roles
  name               = "${local.name}-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.assume[each.value].json
}

resource "aws_iam_role_policy" "this" {
  for_each = toset(["gate", "pipeline", "summary"])
  name     = "only-its-job"
  role     = aws_iam_role.this[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = local.policies[each.key] })
}

resource "aws_iam_role_policy" "build" { # names the function, so it's made after it
  name   = "only-its-job"
  role   = aws_iam_role.this["build"].id
  policy = jsonencode({ Version = "2012-10-17", Statement = local.build_policy })
}
