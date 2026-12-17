module "staging_server" {
  source              = "./modules/server"
  providers           = { aws = aws.tooling }
  name                = var.name
  stage               = "staging"
  cidr                = "10.60.0.0/24"
  instance_type       = var.instance_type
  artifact_bucket_arn = aws_s3_bucket.artifacts.arn
  artifact_key_arn    = aws_kms_key.artifacts.arn
}

module "prod_server" {
  source              = "./modules/server"
  providers           = { aws = aws.prod }
  name                = var.name
  stage               = "production"
  cidr                = "10.61.0.0/24"
  instance_type       = var.instance_type
  artifact_bucket_arn = aws_s3_bucket.artifacts.arn
  artifact_key_arn    = aws_kms_key.artifacts.arn
}

# The only door into production for the pipeline. It trusts one principal (the
# pipeline's service role in the tooling account) and can only start and read
# deployments of one application, and read that application's artifacts.
resource "aws_iam_role" "prod_deploy" {
  provider = aws.prod
  name     = "${var.name}-pipeline-deploy"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = aws_iam_role.pipeline.arn }
      Action    = "sts:AssumeRole"
    }]
  })
}

data "aws_caller_identity" "prod" { provider = aws.prod }

resource "aws_iam_role_policy" "prod_deploy" {
  provider = aws.prod
  name     = "deploy-claims-api-only"
  role     = aws_iam_role.prod_deploy.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "OneApplication"
        Effect = "Allow"
        Action = ["codedeploy:CreateDeployment", "codedeploy:GetDeployment", "codedeploy:GetApplication",
        "codedeploy:GetApplicationRevision", "codedeploy:RegisterApplicationRevision"]
        Resource = [module.prod_server.app_arn, module.prod_server.group_arn]
      },
      {
        Sid      = "DeploymentConfig"
        Effect   = "Allow"
        Action   = "codedeploy:GetDeploymentConfig"
        Resource = "arn:aws:codedeploy:${var.region}:${data.aws_caller_identity.prod.account_id}:deploymentconfig:*"
      },
      {
        Sid      = "ReadArtifacts"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:GetBucketLocation", "s3:ListBucket"]
        Resource = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
      },
      {
        Sid      = "DecryptArtifacts"
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:DescribeKey"]
        Resource = aws_kms_key.artifacts.arn
      },
    ]
  })
}
