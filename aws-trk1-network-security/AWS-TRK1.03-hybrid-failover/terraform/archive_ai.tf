# ---------------------------------------------------------------------------
# The archive in the AI: a sync function copies archive documents over the hybrid link into S3;
# an optional Knowledge Base uses the copy as its data source (a Knowledge Base can't crawl a data centre).
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "archive" {
  count         = var.enable_archive_sync ? 1 : 0
  bucket        = "${local.name}-archive-copy-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "archive" {
  count                   = var.enable_archive_sync ? 1 : 0
  bucket                  = aws_s3_bucket.archive[0].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "archive" {
  count  = var.enable_archive_sync ? 1 : 0
  bucket = aws_s3_bucket.archive[0].id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_iam_role" "sync" {
  count              = var.enable_archive_sync ? 1 : 0
  name               = "${local.name}-archive-sync"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "sync_vpc" {
  count      = var.enable_archive_sync ? 1 : 0
  role       = aws_iam_role.sync[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

resource "aws_iam_role_policy" "sync" {
  count = var.enable_archive_sync ? 1 : 0
  role  = aws_iam_role.sync[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "WriteTheArchiveCopy"
      Effect   = "Allow"
      Action   = ["s3:PutObject"]
      Resource = ["${aws_s3_bucket.archive[0].arn}/archive/*"]
    }]
  })
}

data "archive_file" "sync" {
  type        = "zip"
  source_file = "${path.module}/../app/archive_sync.py"
  output_path = "${path.module}/.build/archive_sync.zip"
}

resource "aws_cloudwatch_log_group" "sync" {
  count             = var.enable_archive_sync ? 1 : 0
  name              = "/aws/lambda/${local.name}-archive-sync"
  retention_in_days = 7
}

resource "aws_lambda_function" "sync" {
  count            = var.enable_archive_sync ? 1 : 0
  function_name    = "${local.name}-archive-sync"
  role             = aws_iam_role.sync[0].arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "archive_sync.handler"
  filename         = data.archive_file.sync.output_path
  source_code_hash = data.archive_file.sync.output_base64sha256
  timeout          = 60
  memory_size      = 128

  vpc_config {
    subnet_ids         = aws_subnet.claims[*].id
    security_group_ids = [aws_security_group.reader.id]
  }

  environment {
    variables = {
      ARCHIVE_URL = "http://archive.halcyon.internal:8080"
      BUCKET      = aws_s3_bucket.archive[0].id
    }
  }

  depends_on = [aws_iam_role_policy_attachment.sync_vpc, aws_iam_role_policy.sync, aws_cloudwatch_log_group.sync]
}

# ---------------------------------------------------------------- Knowledge Base (gated)
resource "aws_s3vectors_vector_bucket" "archive" {
  count              = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  vector_bucket_name = "${local.name}-vectors-${local.suffix}"
  force_destroy      = true
}

resource "aws_s3vectors_index" "archive" {
  count              = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  vector_bucket_name = aws_s3vectors_vector_bucket.archive[0].vector_bucket_name
  index_name         = "archive-index"
  data_type          = "float32"
  dimension          = var.embedding_dimension
  distance_metric    = "cosine"
  metadata_configuration {
    non_filterable_metadata_keys = ["AMAZON_BEDROCK_TEXT", "AMAZON_BEDROCK_METADATA"]
  }
}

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
  count              = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  name               = "${local.name}-kb"
  assume_role_policy = data.aws_iam_policy_document.kb_trust.json
}

resource "aws_iam_role_policy" "kb" {
  count = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  role  = aws_iam_role.kb[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "Embed", Effect = "Allow", Action = ["bedrock:InvokeModel"], Resource = [local.embedding_model_arn] },
      { Sid = "ListArchive", Effect = "Allow", Action = ["s3:ListBucket"], Resource = [aws_s3_bucket.archive[0].arn] },
      { Sid = "ReadArchive", Effect = "Allow", Action = ["s3:GetObject"], Resource = ["${aws_s3_bucket.archive[0].arn}/archive/*"] },
      {
        Sid      = "Vectors"
        Effect   = "Allow"
        Action   = ["s3vectors:PutVectors", "s3vectors:GetVectors", "s3vectors:DeleteVectors", "s3vectors:QueryVectors", "s3vectors:GetIndex"]
        Resource = [aws_s3vectors_index.archive[0].index_arn]
      }
    ]
  })
}

resource "time_sleep" "kb_role" {
  count           = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  create_duration = "20s"
  depends_on      = [aws_iam_role_policy.kb]
}

resource "aws_bedrockagent_knowledge_base" "archive" {
  count       = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  name        = "${local.name}-archive-kb"
  description = "Halcyon Mutual claims archive copy (fictional)"
  role_arn    = aws_iam_role.kb[0].arn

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
      index_arn = aws_s3vectors_index.archive[0].index_arn
    }
  }

  depends_on = [time_sleep.kb_role]
}

resource "aws_bedrockagent_data_source" "archive" {
  count                = var.enable_archive_sync && var.enable_archive_kb ? 1 : 0
  knowledge_base_id    = aws_bedrockagent_knowledge_base.archive[0].id
  name                 = "archive-copy"
  data_deletion_policy = "RETAIN"
  data_source_configuration {
    type = "S3"
    s3_configuration {
      bucket_arn         = aws_s3_bucket.archive[0].arn
      inclusion_prefixes = ["archive/"]
    }
  }
}
