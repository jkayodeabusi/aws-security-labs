resource "aws_cloudwatch_log_group" "build" {
  provider          = aws.tooling
  name              = "/aws/codebuild/${var.name}-build"
  retention_in_days = 7
}

# Pre-created so terraform destroy removes it (CodeBuild names it project-report).
resource "aws_codebuild_report_group" "tests" {
  provider       = aws.tooling
  name           = "${var.name}-build-claims-tests"
  type           = "TEST"
  delete_reports = true
  export_config { type = "NO_EXPORT" }
}

resource "aws_iam_role" "build" {
  provider = aws.tooling
  name     = "${var.name}-build"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "codebuild.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "build" {
  provider = aws.tooling
  name     = "build"
  role     = aws_iam_role.build.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"], Resource = "${aws_s3_bucket.artifacts.arn}/*" },
      { Effect = "Allow", Action = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"], Resource = aws_kms_key.artifacts.arn },
      { Effect = "Allow", Action = ["codeartifact:GetAuthorizationToken", "codeartifact:GetRepositoryEndpoint", "codeartifact:ReadFromRepository"],
      Resource = [aws_codeartifact_domain.halcyon.arn, aws_codeartifact_repository.claims.arn, aws_codeartifact_repository.pypi_store.arn, "arn:aws:codeartifact:${var.region}:${var.tooling_account_id}:package/${aws_codeartifact_domain.halcyon.domain}/*"] },
      { Effect = "Allow", Action = "sts:GetServiceBearerToken", Resource = "*", Condition = { StringEquals = { "sts:AWSServiceName" = "codeartifact.amazonaws.com" } } },
      { Effect = "Allow", Action = ["codebuild:CreateReportGroup", "codebuild:CreateReport", "codebuild:UpdateReport", "codebuild:BatchPutTestCases"], Resource = aws_codebuild_report_group.tests.arn },
    ]
  })
}

resource "aws_codebuild_project" "build" {
  provider       = aws.tooling
  name           = "${var.name}-build"
  description    = "Install through CodeArtifact, run the tests, package the revision"
  service_role   = aws_iam_role.build.arn
  encryption_key = aws_kms_key.artifacts.arn
  build_timeout  = 10

  source {
    type      = "CODEPIPELINE"
    buildspec = "${var.app_path}/buildspec.yml"
  }
  artifacts { type = "CODEPIPELINE" }

  environment {
    compute_type = "BUILD_GENERAL1_SMALL"
    image        = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    type         = "LINUX_CONTAINER"
    environment_variable {
      name  = "CA_DOMAIN"
      value = aws_codeartifact_domain.halcyon.domain
    }
    environment_variable {
      name  = "CA_OWNER"
      value = var.tooling_account_id
    }
    environment_variable {
      name  = "CA_REPO"
      value = aws_codeartifact_repository.claims.repository
    }
  }

  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.build.name }
  }
}
