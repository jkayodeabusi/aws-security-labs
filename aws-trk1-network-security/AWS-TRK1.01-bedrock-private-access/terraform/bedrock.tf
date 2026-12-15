# ---------------------------------------------------------------------------
# The private assistant: claim documents -> Knowledge Base on S3 Vectors -> answers with citations.
# ---------------------------------------------------------------------------

# ---------- the documents ----------
resource "aws_s3_bucket" "claims_docs" {
  bucket        = "${local.name}-claims-docs-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "claims_docs" {
  bucket                  = aws_s3_bucket.claims_docs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "claims_docs" {
  bucket = aws_s3_bucket.claims_docs.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "claims_docs" {
  bucket = aws_s3_bucket.claims_docs.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" } # customer-managed KMS keys: AWS-TRK1.08
  }
}

# Deny any access to the claim files that doesn't come through Halcyon's VPC endpoint,
# except Bedrock's own service role (ingestion) and the account's admins who run Terraform.
resource "aws_s3_bucket_policy" "claims_docs" {
  bucket = aws_s3_bucket.claims_docs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.claims_docs.arn, "${aws_s3_bucket.claims_docs.arn}/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
      {
        Sid       = "AssistantOnlyThroughTheVpcEndpoint"
        Effect    = "Deny"
        Principal = { AWS = aws_iam_role.assistant.arn }
        Action    = "s3:*"
        Resource  = [aws_s3_bucket.claims_docs.arn, "${aws_s3_bucket.claims_docs.arn}/*"]
        Condition = { StringNotEquals = { "aws:SourceVpce" = aws_vpc_endpoint.s3.id } }
      }
    ]
  })
  depends_on = [aws_s3_bucket_public_access_block.claims_docs]
}

resource "aws_s3_object" "claims_docs" {
  for_each     = fileset("${path.module}/../data/claims-docs", "*.md")
  bucket       = aws_s3_bucket.claims_docs.id
  key          = "claims-docs/${each.value}"
  source       = "${path.module}/../data/claims-docs/${each.value}"
  etag         = filemd5("${path.module}/../data/claims-docs/${each.value}")
  content_type = "text/markdown"
}

# ---------- the vectors ----------
resource "aws_s3vectors_vector_bucket" "claims" {
  vector_bucket_name = "${local.name}-vectors-${local.suffix}"
  force_destroy      = true
}

resource "aws_s3vectors_index" "claims" {
  vector_bucket_name = aws_s3vectors_vector_bucket.claims.vector_bucket_name
  index_name         = "claims-index"
  data_type          = "float32"
  dimension          = var.embedding_dimension
  distance_metric    = "cosine"

  metadata_configuration {
    # Bedrock stores the chunk text and its metadata alongside each vector; they don't need to be filterable.
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"]
  }
}

# ---------- the Knowledge Base's own identity ----------
data "aws_iam_policy_document" "kb_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${local.partition}:bedrock:${var.region}:${local.account}:knowledge-base/*"]
    }
  }
}

resource "aws_iam_role" "kb" {
  name               = "${local.name}-kb"
  assume_role_policy = data.aws_iam_policy_document.kb_trust.json
}

resource "aws_iam_role_policy" "kb" {
  role = aws_iam_role.kb.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "Embed", Effect = "Allow", Action = ["bedrock:InvokeModel"], Resource = [local.embedding_model_arn] },
      { Sid = "ReadClaimDocs", Effect = "Allow", Action = ["s3:ListBucket"], Resource = [aws_s3_bucket.claims_docs.arn] },
      { Sid = "ReadClaimDocObjects", Effect = "Allow", Action = ["s3:GetObject"], Resource = ["${aws_s3_bucket.claims_docs.arn}/claims-docs/*"] },
      {
        Sid      = "WriteAndQueryVectors"
        Effect   = "Allow"
        Action   = ["s3vectors:PutVectors", "s3vectors:GetVectors", "s3vectors:DeleteVectors", "s3vectors:QueryVectors", "s3vectors:GetIndex"]
        Resource = [aws_s3vectors_index.claims.index_arn]
      }
    ]
  })
}

# IAM is eventually consistent: give the new role a moment before Bedrock tries to assume it.
resource "time_sleep" "kb_role" {
  create_duration = "20s"
  depends_on      = [aws_iam_role_policy.kb]
}

resource "aws_bedrockagent_knowledge_base" "claims" {
  name        = "${local.name}-claims-kb"
  description = "Halcyon Mutual claim handling documents (fictional)"
  role_arn    = aws_iam_role.kb.arn

  knowledge_base_configuration {
    type = "VECTOR"
    vector_knowledge_base_configuration {
      embedding_model_arn = local.embedding_model_arn
      embedding_model_configuration {
        bedrock_embedding_model_configuration {
          dimensions          = var.embedding_dimension
          embedding_data_type = "FLOAT32"
        }
      }
    }
  }

  storage_configuration {
    type = "S3_VECTORS"
    s3_vectors_configuration {
      index_arn = aws_s3vectors_index.claims.index_arn
    }
  }

  depends_on = [time_sleep.kb_role]
}

resource "aws_bedrockagent_data_source" "claims_docs" {
  knowledge_base_id    = aws_bedrockagent_knowledge_base.claims.id
  name                 = "claims-docs"
  data_deletion_policy = "RETAIN" # teardown deletes the whole vector bucket anyway

  data_source_configuration {
    type = "S3"
    s3_configuration {
      bucket_arn         = aws_s3_bucket.claims_docs.arn
      inclusion_prefixes = ["claims-docs/"]
    }
  }
}

# ---------- optional: model invocation logging (account + region wide) ----------
resource "aws_cloudwatch_log_group" "invocations" {
  count             = var.enable_bedrock_invocation_logging ? 1 : 0
  name              = "/halcyon/trk101/bedrock-invocations"
  retention_in_days = 7
}

data "aws_iam_policy_document" "invocation_logging_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["bedrock.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
  }
}

resource "aws_iam_role" "invocation_logging" {
  count              = var.enable_bedrock_invocation_logging ? 1 : 0
  name               = "${local.name}-bedrock-invocation-logging"
  assume_role_policy = data.aws_iam_policy_document.invocation_logging_trust.json
}

resource "aws_iam_role_policy" "invocation_logging" {
  count = var.enable_bedrock_invocation_logging ? 1 : 0
  role  = aws_iam_role.invocation_logging[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = ["${aws_cloudwatch_log_group.invocations[0].arn}:*"]
    }]
  })
}

resource "aws_bedrock_model_invocation_logging_configuration" "region" {
  count = var.enable_bedrock_invocation_logging ? 1 : 0
  logging_config {
    text_data_delivery_enabled      = true
    embedding_data_delivery_enabled = false
    image_data_delivery_enabled     = false
    video_data_delivery_enabled     = false
    cloudwatch_config {
      log_group_name = aws_cloudwatch_log_group.invocations[0].name
      role_arn       = aws_iam_role.invocation_logging[0].arn
    }
  }
  depends_on = [aws_iam_role_policy.invocation_logging]
}
