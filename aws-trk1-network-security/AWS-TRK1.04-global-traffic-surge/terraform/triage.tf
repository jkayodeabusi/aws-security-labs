# ---------------------------------------------------------------------------
# Photo triage: an upload to photos/ starts a Lambda that asks Rekognition for labels and writes a triage
# result. General labels can't judge hail severity: that needs Rekognition Custom Labels (billed per hour while
# the model runs, so it's a console-guide step) and an adjuster for uncertain or expensive cases.
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "photos" {
  bucket        = "${local.name}-photos-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "photos" {
  bucket                  = aws_s3_bucket.photos.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "photos" {
  bucket = aws_s3_bucket.photos.id
  rule {
    id     = "expire-uploads"
    status = "Enabled"
    filter { prefix = "photos/" }
    expiration { days = 30 }
  }
}

resource "aws_iam_role" "triage" {
  name = "${local.name}-triage"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "triage_logs" {
  role       = aws_iam_role.triage.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}

resource "aws_iam_role_policy" "triage" {
  role = aws_iam_role.triage.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReadPhotos", Effect = "Allow", Action = ["s3:GetObject"], Resource = ["${aws_s3_bucket.photos.arn}/photos/*"] },
      { Sid = "WriteResults", Effect = "Allow", Action = ["s3:PutObject"], Resource = ["${aws_s3_bucket.photos.arn}/triage/*"] },
      { Sid = "Labels", Effect = "Allow", Action = ["rekognition:DetectLabels"], Resource = "*" }
    ]
  })
}

data "archive_file" "triage" {
  type        = "zip"
  source_file = "${path.module}/../app/triage.py"
  output_path = "${path.module}/.build/triage.zip"
}

resource "aws_cloudwatch_log_group" "triage" {
  name              = "/aws/lambda/${local.name}-triage"
  retention_in_days = 7
}

resource "aws_lambda_function" "triage" {
  function_name    = "${local.name}-triage"
  role             = aws_iam_role.triage.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "triage.handler"
  filename         = data.archive_file.triage.output_path
  source_code_hash = data.archive_file.triage.output_base64sha256
  timeout          = 30
  depends_on       = [aws_iam_role_policy_attachment.triage_logs, aws_cloudwatch_log_group.triage]
}

resource "aws_lambda_permission" "photos" {
  statement_id  = "AllowS3"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.triage.function_name
  principal     = "s3.amazonaws.com"
  source_arn    = aws_s3_bucket.photos.arn
}

resource "aws_s3_bucket_notification" "photos" {
  bucket = aws_s3_bucket.photos.id
  lambda_function {
    lambda_function_arn = aws_lambda_function.triage.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "photos/"
  }
  depends_on = [aws_lambda_permission.photos]
}
