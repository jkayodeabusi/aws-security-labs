resource "aws_cloudwatch_log_group" "build" {
  for_each          = toset(["gate", "build"])
  name              = "/aws/codebuild/${local.name}-${each.key}"
  retention_in_days = 1
}

resource "aws_codebuild_project" "step" {
  for_each      = toset(["gate", "build"])
  name          = "${local.name}-${each.key}"
  description   = each.key == "gate" ? "Secrets, parts list, who may sign. Can't sign anything itself" : "Builds, pushes and signs. The only role that can sign"
  service_role  = aws_iam_role.this[each.key].arn
  build_timeout = 20
  artifacts { type = "CODEPIPELINE" }
  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    privileged_mode = each.key == "build" # docker build
    dynamic "environment_variable" {
      for_each = {
        NAME             = local.name
        REGISTRY         = local.registry
        BUCKET           = aws_s3_bucket.chain.id
        DOMAIN           = aws_codeartifact_domain.this.domain
        FUNCTION         = aws_lambda_function.summary.function_name
        FUNCTION_PROFILE = aws_signer_signing_profile.functions.name
        IMAGE_PROFILE    = aws_signer_signing_profile.images.arn
        REVIEW_MODEL     = var.bedrock_model_id
      }
      content {
        name  = environment_variable.key
        value = environment_variable.value
      }
    }
  }
  source {
    type      = "CODEPIPELINE"
    buildspec = "pipeline/${each.key}.yml"
  }
  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.build[each.key].name }
  }
}

resource "aws_codepipeline" "chain" {
  name          = "${local.name}-chain"
  role_arn      = aws_iam_role.this["pipeline"].arn
  pipeline_type = "V2"
  artifact_store {
    location = aws_s3_bucket.chain.id
    type     = "S3"
  }
  stage {
    name = "Source"
    action {
      name             = "Commit"
      category         = "Source"
      owner            = "AWS"
      provider         = "S3"
      version          = "1"
      output_artifacts = ["source"]
      configuration    = { S3Bucket = aws_s3_bucket.chain.id, S3ObjectKey = "source/source.zip", PollForSourceChanges = "false" }
    }
  }
  dynamic "stage" {
    for_each = { "1" = ["Gate", "gate", "Test"], "2" = ["Build-and-sign", "build", "Build"] }
    content {
      name = stage.value[0]
      action {
        name            = stage.value[0]
        category        = stage.value[2]
        owner           = "AWS"
        provider        = "CodeBuild"
        version         = "1"
        input_artifacts = ["source"]
        configuration   = { ProjectName = aws_codebuild_project.step[stage.value[1]].name }
      }
    }
  }
  depends_on = [aws_iam_role_policy.this, aws_iam_role_policy.build]
}
