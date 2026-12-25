data "aws_caller_identity" "me" {}
data "aws_organizations_organization" "org" {}

resource "random_id" "suffix" {
  byte_length = 3
}

# The governance bucket: only this account writes the rules; Hook roles across the Organization read them.
resource "aws_s3_bucket" "rules" {
  bucket        = "halcyon-trk202-guard-rules-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "rules" {
  bucket                  = aws_s3_bucket.rules.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "rules" {
  bucket = aws_s3_bucket.rules.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_policy" "rules" {
  bucket     = aws_s3_bucket.rules.id
  depends_on = [aws_s3_bucket_public_access_block.rules]
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "HookRolesInTheOrgRead"
        Effect    = "Allow"
        Principal = { AWS = "*" }
        Action    = ["s3:GetObject", "s3:GetObjectVersion", "s3:ListBucket"]
        Resource  = [aws_s3_bucket.rules.arn, "${aws_s3_bucket.rules.arn}/*"]
        Condition = {
          StringEquals = { "aws:PrincipalOrgID" = data.aws_organizations_organization.org.id }
          ArnLike      = { "aws:PrincipalArn" = "arn:aws:iam::*:role/halcyon-trk202-hook-exec" }
        }
      },
      {
        Sid       = "TLSOnly"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.rules.arn, "${aws_s3_bucket.rules.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }
    ]
  })
}

resource "aws_s3_object" "rules" {
  bucket       = aws_s3_bucket.rules.id
  key          = "rules/halcyon.guard"
  source       = "${path.module}/../rules/halcyon.guard"
  etag         = filemd5("${path.module}/../rules/halcyon.guard")
  content_type = "text/plain"
  depends_on   = [aws_s3_bucket_versioning.rules] # otherwise the first upload can land before versioning is on, with no version ID
}
