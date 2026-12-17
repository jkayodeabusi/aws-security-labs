data "aws_caller_identity" "tooling" { provider = aws.tooling }

# Cross-account deploys need a customer managed key: the default aws/s3 key
# can't be shared with another account. Refer to it by ARN, never by alias.
resource "aws_kms_key" "artifacts" {
  provider                = aws.tooling
  description             = "${var.name} pipeline artifacts"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "ToolingAccountAdmin"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${var.tooling_account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid    = "ProdReadsArtifacts"
        Effect = "Allow"
        Principal = { AWS = [
          aws_iam_role.prod_deploy.arn,
          module.prod_server.instance_role_arn,
        ] }
        Action   = ["kms:Decrypt", "kms:DescribeKey"]
        Resource = "*"
      },
    ]
  })
}

resource "aws_kms_alias" "artifacts" {
  provider      = aws.tooling
  name          = "alias/${var.name}-artifacts"
  target_key_id = aws_kms_key.artifacts.key_id
}

resource "aws_s3_bucket" "artifacts" {
  provider      = aws.tooling
  bucket_prefix = "${var.name}-artifacts-"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  provider                = aws.tooling
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  provider = aws.tooling
  bucket   = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.artifacts.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_policy" "artifacts" {
  provider = aws.tooling
  bucket   = aws_s3_bucket.artifacts.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "TLSOnly"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid    = "ProdReadsArtifacts"
        Effect = "Allow"
        Principal = { AWS = [
          aws_iam_role.prod_deploy.arn,
          module.prod_server.instance_role_arn,
        ] }
        Action   = ["s3:GetObject", "s3:GetObjectVersion", "s3:GetBucketLocation", "s3:ListBucket"]
        Resource = [aws_s3_bucket.artifacts.arn, "${aws_s3_bucket.artifacts.arn}/*"]
      },
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.artifacts]
}
