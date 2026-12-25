resource "aws_s3_bucket" "chain" {
  bucket        = "${local.name}-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "chain" { # Signer signs one version of an object, not a name
  bucket = aws_s3_bucket.chain.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_public_access_block" "chain" {
  bucket                  = aws_s3_bucket.chain.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
