# ---- The release pipeline: evaluate, then deploy. A failed evaluation ends the run, so the deploy stage never starts.
data "archive_file" "source" {
  type        = "zip"
  output_path = "${path.module}/.build/source.zip"
  source_dir  = "${path.module}/.."
  excludes    = ["terraform", "guide", "architecture", "evidence", "app/agent/__pycache__", "app/eval/__pycache__", "scripts/__pycache__", "README.md", "COST.md"]
}

resource "aws_s3_object" "source" {
  bucket = aws_s3_bucket.data.id
  key    = "release/source.zip"
  source = data.archive_file.source.output_path
  etag   = data.archive_file.source.output_md5
  # CodePipeline follows versions of this file, so versioning has to be on before the first upload.
  depends_on = [aws_s3_bucket_versioning.data]
}

resource "aws_iam_role" "gate" {
  name               = "${local.name}-gate"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

resource "aws_iam_role" "deploy" {
  name               = "${local.name}-deploy"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

locals {
  build_basics = [
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
    { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject"], Resource = "${aws_s3_bucket.data.arn}/*" },
  ]
}

# The gate can read prompts, ask models and register a candidate. It can't approve one, and it can't deploy.
resource "aws_iam_role_policy" "gate" {
  name = "evaluate-only"
  role = aws_iam_role.gate.id
  policy = jsonencode({ Version = "2012-10-17", Statement = concat(local.build_basics, [
    { Effect = "Allow", Action = "bedrock:GetPrompt", Resource = "${aws_bedrockagent_prompt.triage.arn}*" },
    { Effect = "Allow", Action = "sagemaker:InvokeEndpoint", Resource = "arn:aws:sagemaker:${var.region}:${local.account}:endpoint/${local.name}*" },
    { Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "arn:aws:bedrock:${var.region}::foundation-model/*" },
    { Effect = "Allow", Action = ["sagemaker:CreateModelPackage"], Resource = [aws_sagemaker_model_package_group.triage.arn, "arn:aws:sagemaker:${var.region}:${local.account}:model-package/${aws_sagemaker_model_package_group.triage.model_package_group_name}/*"] },
    { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:DescribeImages"], Resource = aws_ecr_repository.model.arn },
  ]) })
}

resource "aws_iam_role_policy" "deploy" {
  name = "move-the-agent"
  role = aws_iam_role.deploy.id
  policy = jsonencode({ Version = "2012-10-17", Statement = concat(local.build_basics, [
    { Effect = "Allow", Action = ["bedrock-agentcore:GetAgentRuntime", "bedrock-agentcore:UpdateAgentRuntime", "bedrock-agentcore:GetAgentRuntimeEndpoint", "bedrock-agentcore:UpdateAgentRuntimeEndpoint"],
    Resource = ["${aws_bedrockagentcore_agent_runtime.triage.agent_runtime_arn}", "${aws_bedrockagentcore_agent_runtime.triage.agent_runtime_arn}/*"] },
    { Effect = "Allow", Action = "iam:PassRole", Resource = aws_iam_role.agent.arn },
  ]) })
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "/aws/codebuild/${local.name}"
  retention_in_days = 1
}

resource "aws_codebuild_project" "step" {
  for_each = {
    gate   = { role = aws_iam_role.gate.arn, spec = "pipeline/gate.yml", size = "BUILD_GENERAL1_SMALL", type = "CODEPIPELINE" }
    deploy = { role = aws_iam_role.deploy.arn, spec = "pipeline/deploy.yml", size = "BUILD_GENERAL1_SMALL", type = "CODEPIPELINE" }
    model  = { role = aws_iam_role.gate.arn, spec = "pipeline/model.yml", size = "BUILD_GENERAL1_LARGE", type = "S3" }
  }
  name          = "${local.name}-${each.key}"
  service_role  = each.value.role
  build_timeout = 30
  artifacts { type = each.value.type == "S3" ? "NO_ARTIFACTS" : "CODEPIPELINE" }
  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = each.value.size
    image           = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    privileged_mode = each.key == "model" # docker build
    dynamic "environment_variable" {
      for_each = {
        PROMPT_ID   = aws_bedrockagent_prompt.triage.id
        BACKEND     = local.backend
        MODEL       = local.model
        RUNTIME_ID  = aws_bedrockagentcore_agent_runtime.triage.agent_runtime_id
        BUCKET      = aws_s3_bucket.data.id
        REPO        = aws_ecr_repository.model.repository_url
        MODEL_GROUP = aws_sagemaker_model_package_group.triage.model_package_group_name
        JUDGE_MODEL = var.bedrock_model_id
      }
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }
  source {
    type      = each.value.type
    location  = each.value.type == "S3" ? "${aws_s3_bucket.data.id}/${aws_s3_object.source.key}" : null
    buildspec = each.value.spec
  }
  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.build.name }
  }
}

resource "aws_iam_role" "pipeline" {
  name               = "${local.name}-pipeline"
  assume_role_policy = data.aws_iam_policy_document.assume["codepipeline"].json
}

resource "aws_iam_role_policy" "pipeline" {
  name = "run-the-stages"
  role = aws_iam_role.pipeline.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    # CodePipeline copies the source file with its tags, so the role must read and write tags too.
    { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObjectTagging", "s3:PutObjectVersionTagging", "s3:GetObjectTagging", "s3:GetObjectVersionTagging", "s3:PutObject", "s3:GetBucketVersioning", "s3:ListBucket"], Resource = [aws_s3_bucket.data.arn, "${aws_s3_bucket.data.arn}/*"] },
    { Effect = "Allow", Action = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"], Resource = [aws_codebuild_project.step["gate"].arn, aws_codebuild_project.step["deploy"].arn] },
  ] })
}

resource "aws_codepipeline" "release" {
  name          = "${local.name}-release"
  role_arn      = aws_iam_role.pipeline.arn
  pipeline_type = "V2"
  variable {
    name          = "PROMPT_VERSION"
    description   = "The published prompt version to release"
    default_value = "1"
  }
  artifact_store {
    location = aws_s3_bucket.data.id
    type     = "S3"
  }
  stage {
    name = "Source"
    action {
      name             = "Code-and-golden-claims"
      category         = "Source"
      owner            = "AWS"
      provider         = "S3"
      version          = "1"
      output_artifacts = ["source"]
      configuration    = { S3Bucket = aws_s3_bucket.data.id, S3ObjectKey = aws_s3_object.source.key, PollForSourceChanges = "false" }
    }
  }
  stage {
    name = "Evaluate"
    action {
      name            = "Golden-claims"
      category        = "Test"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["source"]
      configuration = {
        ProjectName          = aws_codebuild_project.step["gate"].name
        EnvironmentVariables = jsonencode([{ name = "PROMPT_VERSION", value = "#{variables.PROMPT_VERSION}", type = "PLAINTEXT" }])
      }
    }
  }
  stage {
    name = "Deploy"
    action {
      name            = "Move-production"
      category        = "Build"
      owner           = "AWS"
      provider        = "CodeBuild"
      version         = "1"
      input_artifacts = ["source"]
      configuration = {
        ProjectName          = aws_codebuild_project.step["deploy"].name
        EnvironmentVariables = jsonencode([{ name = "PROMPT_VERSION", value = "#{variables.PROMPT_VERSION}", type = "PLAINTEXT" }])
      }
    }
  }
  depends_on = [aws_iam_role_policy.pipeline]
}
