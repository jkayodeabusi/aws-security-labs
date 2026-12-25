data "aws_caller_identity" "me" {}

resource "random_id" "suffix" { byte_length = 4 }

locals {
  name    = "halcyon-trk205"
  id      = replace(local.name, "-", "_") # AgentCore names can't hold a hyphen
  account = data.aws_caller_identity.me.account_id
  backend = var.enable_sagemaker_endpoint ? "sagemaker" : "bedrock"
  model   = var.enable_sagemaker_endpoint ? local.name : var.bedrock_model_id
}

resource "aws_s3_bucket" "data" {
  bucket        = "${local.name}-data-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "data" {
  bucket = aws_s3_bucket.data.id
  versioning_configuration { status = "Enabled" } # CodePipeline needs it
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "aws_iam_policy_document" "assume" {
  for_each = toset(["lambda", "codebuild", "codepipeline", "sagemaker", "bedrock", "bedrock-agentcore"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
    dynamic "condition" { # these services send the account they act for
      for_each = contains(["bedrock", "bedrock-agentcore"], each.key) ? [1] : []
      content {
        test     = "StringEquals"
        variable = "aws:SourceAccount"
        values   = [local.account]
      }
    }
  }
}
