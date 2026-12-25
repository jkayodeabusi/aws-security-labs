# ---- The self-hosted model: built and scored in CodeBuild, versioned in the Model Registry
resource "aws_ecr_repository" "model" {
  name                 = "${local.name}/model"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

resource "aws_sagemaker_model_package_group" "triage" {
  model_package_group_name        = "${local.name}-triage"
  model_package_group_description = "Every model the triage agent has used or could use, with its score and who approved it"
}

resource "aws_iam_role" "model" {
  name               = "${local.name}-model"
  assume_role_policy = data.aws_iam_policy_document.assume["sagemaker"].json
}

resource "aws_iam_role_policy" "model" {
  name = "run-the-model"
  role = aws_iam_role.model.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject"], Resource = "${aws_s3_bucket.data.arn}/*" },
    { Effect = "Allow", Action = ["s3:ListBucket", "s3:GetBucketLocation"], Resource = aws_s3_bucket.data.arn },
    { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability"], Resource = aws_ecr_repository.model.arn },
    { Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"], Resource = "arn:aws:logs:${var.region}:${local.account}:log-group:/aws/sagemaker/*" },
    { Effect = "Allow", Action = "cloudwatch:PutMetricData", Resource = "*" },
  ] })
}
