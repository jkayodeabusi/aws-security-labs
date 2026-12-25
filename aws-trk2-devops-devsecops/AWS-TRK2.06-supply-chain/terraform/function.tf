# The claim summary function: signed code (its prompt is inside the zip), and a secret it reads when it runs.
ephemeral "aws_secretsmanager_random_password" "partner" {
  password_length     = 40
  exclude_punctuation = true
}

resource "aws_secretsmanager_secret" "partner" {
  name                    = "${local.name}/partner-api"
  description             = "The repair partner's API token"
  recovery_window_in_days = 0 # a lab: delete at once
}

resource "aws_secretsmanager_secret_version" "partner" {
  secret_id                = aws_secretsmanager_secret.partner.id
  secret_string_wo         = ephemeral.aws_secretsmanager_random_password.partner.random_password # write-only: never in the state file
  secret_string_wo_version = 1
}

data "archive_file" "summary" {
  type        = "zip"
  source_dir  = "${path.module}/../app/summary"
  output_path = "${path.module}/.build/summary.zip"
  excludes    = ["__pycache__", "test_handler.py"]
}

resource "aws_s3_object" "unsigned" {
  bucket     = aws_s3_bucket.chain.id
  key        = "unsigned/first.zip"
  source     = data.archive_file.summary.output_path
  etag       = data.archive_file.summary.output_md5
  depends_on = [aws_s3_bucket_versioning.chain]
}

resource "aws_signer_signing_job" "first" {
  profile_name = aws_signer_signing_profile.functions.name
  source {
    s3 {
      bucket  = aws_s3_bucket.chain.id
      key     = aws_s3_object.unsigned.key
      version = aws_s3_object.unsigned.version_id
    }
  }
  destination {
    s3 {
      bucket = aws_s3_bucket.chain.id
      prefix = "signed/first-"
    }
  }
}

resource "aws_cloudwatch_log_group" "summary" {
  name              = "/aws/lambda/${local.name}-summary"
  retention_in_days = 1
}

resource "aws_lambda_function" "summary" {
  function_name           = "${local.name}-summary"
  role                    = aws_iam_role.this["summary"].arn
  runtime                 = "python3.13"
  handler                 = "handler.handler"
  timeout                 = 30
  s3_bucket               = aws_signer_signing_job.first.signed_object[0].s3[0].bucket
  s3_key                  = aws_signer_signing_job.first.signed_object[0].s3[0].key
  code_signing_config_arn = aws_lambda_code_signing_config.enforce.arn
  environment { variables = { SECRET_ID = aws_secretsmanager_secret.partner.arn, MODEL_ID = var.bedrock_model_id } }
  lifecycle { ignore_changes = [s3_bucket, s3_key] } # the pipeline releases new code
  depends_on = [aws_cloudwatch_log_group.summary, aws_iam_role_policy.this]
}
