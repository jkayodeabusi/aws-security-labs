# Team 3 (receipts): work that arrives now and then. A file lands in S3, a function reads it, nothing runs in between.
data "archive_file" "receipts" {
  type        = "zip"
  output_path = "${path.module}/.build/receipts.zip"
  source_file = "${path.module}/../app/receipts/handler.py"
}

resource "aws_iam_role" "receipts" {
  name               = "${local.name}-receipts"
  assume_role_policy = data.aws_iam_policy_document.assume["lambda"].json
}

resource "aws_cloudwatch_log_group" "receipts" {
  name              = "/aws/lambda/${local.name}-receipts"
  retention_in_days = 1
}

resource "aws_iam_role_policy" "receipts" {
  name = "read-in-write-out"
  role = aws_iam_role.receipts.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "s3:GetObject", Resource = "${aws_s3_bucket.data.arn}/receipts/in/*" },
    { Effect = "Allow", Action = "s3:PutObject", Resource = "${aws_s3_bucket.data.arn}/receipts/out/*" },
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.receipts.arn}:*" },
  ] })
}

resource "aws_lambda_function" "receipts" {
  function_name    = "${local.name}-receipts"
  role             = aws_iam_role.receipts.arn
  filename         = data.archive_file.receipts.output_path
  source_code_hash = data.archive_file.receipts.output_base64sha256
  handler          = "handler.handler"
  runtime          = "python3.13"
  architectures    = ["arm64"]
  timeout          = 15
  depends_on       = [aws_cloudwatch_log_group.receipts]
}

resource "aws_lambda_permission" "s3" {
  function_name  = aws_lambda_function.receipts.function_name
  action         = "lambda:InvokeFunction"
  principal      = "s3.amazonaws.com"
  source_arn     = aws_s3_bucket.data.arn
  source_account = data.aws_caller_identity.me.account_id
}

resource "aws_s3_bucket_notification" "receipts" {
  bucket = aws_s3_bucket.data.id
  lambda_function {
    lambda_function_arn = aws_lambda_function.receipts.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = "receipts/in/"
  }
  depends_on = [aws_lambda_permission.s3]
}
