resource "aws_iam_role" "pipeline" {
  provider = aws.tooling
  name     = "${var.name}-pipeline"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "codepipeline.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "pipeline" {
  provider = aws.tooling
  name     = "pipeline"
  role     = aws_iam_role.pipeline.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion", "s3:PutObject", "s3:GetBucketVersioning"], Resource = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"] },
      { Effect = "Allow", Action = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey*", "kms:DescribeKey"], Resource = aws_kms_key.artifacts.arn },
      # Connections may report either ARN prefix; allow both names for the one connection.
      { Effect = "Allow", Action = ["codestar-connections:UseConnection", "codeconnections:UseConnection"],
        Resource = distinct([
          replace(aws_codestarconnections_connection.github.arn, "codestar-connections", "codeconnections"),
          replace(aws_codestarconnections_connection.github.arn, "codeconnections", "codestar-connections"),
      ]) },
      { Effect = "Allow", Action = ["codebuild:StartBuild", "codebuild:BatchGetBuilds"], Resource = aws_codebuild_project.build.arn },
      { Effect = "Allow", Action = ["codedeploy:CreateDeployment", "codedeploy:GetDeployment", "codedeploy:GetApplication", "codedeploy:GetApplicationRevision", "codedeploy:RegisterApplicationRevision"],
      Resource = [module.staging_server.app_arn, module.staging_server.group_arn] },
      { Effect = "Allow", Action = "codedeploy:GetDeploymentConfig", Resource = "arn:aws:codedeploy:${var.region}:${var.tooling_account_id}:deploymentconfig:*" },
      { Sid = "OnlyDoorToProd", Effect = "Allow", Action = "sts:AssumeRole", Resource = aws_iam_role.prod_deploy.arn },
    ]
  })
}

resource "aws_codepipeline" "claims" {
  provider       = aws.tooling
  name           = "${var.name}-claims"
  role_arn       = aws_iam_role.pipeline.arn
  pipeline_type  = "V2"
  execution_mode = "QUEUED"

  artifact_store {
    type     = "S3"
    location = aws_s3_bucket.artifacts.bucket
    encryption_key {
      id   = aws_kms_key.artifacts.arn # ARN, not alias: the prod account must resolve it
      type = "KMS"
    }
  }

  trigger {
    provider_type = "CodeStarSourceConnection"
    git_configuration {
      source_action_name = "GitHub"
      push {
        branches { includes = [var.branch] }
        file_paths { includes = ["${var.app_path}/**"] }
      }
    }
  }

  stage {
    name = "Source"
    action {
      name             = "GitHub"
      category         = "Source"
      owner            = "AWS"
      provider         = "CodeStarSourceConnection"
      version          = "1"
      output_artifacts = ["source"]
      configuration = {
        ConnectionArn        = aws_codestarconnections_connection.github.arn
        FullRepositoryId     = var.github_repo
        BranchName           = var.branch
        OutputArtifactFormat = "CODE_ZIP"
      }
    }
  }

  stage {
    name = "Build"
    action {
      name             = "TestAndPackage"
      category         = "Build"
      owner            = "AWS"
      provider         = "CodeBuild"
      version          = "1"
      input_artifacts  = ["source"]
      output_artifacts = ["revision"]
      configuration    = { ProjectName = aws_codebuild_project.build.name }
    }
  }

  stage {
    name = "Staging"
    action {
      name            = "DeployStaging"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "CodeDeploy"
      version         = "1"
      input_artifacts = ["revision"]
      configuration = {
        ApplicationName     = module.staging_server.app_name
        DeploymentGroupName = module.staging_server.group_name
      }
    }
  }

  stage {
    name = "Approve"
    action {
      name     = "ReleaseManagerApproval"
      category = "Approval"
      owner    = "AWS"
      provider = "Manual"
      version  = "1"
      configuration = {
        CustomData = "Staging is serving this commit. Approve to release it to production."
      }
    }
  }

  stage {
    name = "Production"
    action {
      name            = "DeployProduction"
      category        = "Deploy"
      owner           = "AWS"
      provider        = "CodeDeploy"
      version         = "1"
      input_artifacts = ["revision"]
      role_arn        = aws_iam_role.prod_deploy.arn # runs as the narrow role in the prod account
      configuration = {
        ApplicationName     = module.prod_server.app_name
        DeploymentGroupName = module.prod_server.group_name
      }
    }
  }
}
