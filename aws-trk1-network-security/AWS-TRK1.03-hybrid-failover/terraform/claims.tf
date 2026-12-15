# ---------------------------------------------------------------------------
# The claims VPC: private subnets only, the transit gateway attachment, and the claims reader.
# ---------------------------------------------------------------------------
resource "aws_vpc" "claims" {
  cidr_block           = local.claims_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-claims" }
}

resource "aws_subnet" "claims" {
  count             = 2
  vpc_id            = aws_vpc.claims.id
  cidr_block        = cidrsubnet(local.claims_cidr, 8, 10 + count.index) # 10.40.10.0/24, 10.40.11.0/24
  availability_zone = local.azs[count.index]
  tags              = { Name = "${local.name}-claims-${count.index}" }
}

resource "aws_route_table" "claims" {
  vpc_id = aws_vpc.claims.id
  tags   = { Name = "${local.name}-claims" }
}

resource "aws_route" "claims_to_dc" {
  route_table_id         = aws_route_table.claims.id
  destination_cidr_block = local.dc_cidr
  transit_gateway_id     = aws_ec2_transit_gateway.hub.id
  depends_on             = [aws_ec2_transit_gateway_vpc_attachment.claims]
}

resource "aws_route_table_association" "claims" {
  count          = 2
  subnet_id      = aws_subnet.claims[count.index].id
  route_table_id = aws_route_table.claims.id
}

resource "aws_ec2_transit_gateway_vpc_attachment" "claims" {
  transit_gateway_id = aws_ec2_transit_gateway.hub.id
  vpc_id             = aws_vpc.claims.id
  subnet_ids         = aws_subnet.claims[*].id
  dns_support        = "enable"
  tags               = { Name = "${local.name}-claims" }
}

# S3 without the internet, for the archive sync
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.claims.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.claims.id]
  tags              = { Name = "${local.name}-s3" }
}

resource "aws_security_group" "reader" {
  name        = "${local.name}-reader"
  description = "Claims reader and archive sync: out to the archive and S3 only"
  vpc_id      = aws_vpc.claims.id

  egress {
    description = "The archive in the data centre"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [local.dc_cidr]
  }
  egress {
    description     = "S3 through the gateway endpoint"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    prefix_list_ids = [aws_vpc_endpoint.s3.prefix_list_id]
  }
}

# ---------------------------------------------------------------------------
# Lambda functions
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "reader" {
  name               = "${local.name}-reader"
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

resource "aws_iam_role_policy_attachment" "reader_vpc" {
  role       = aws_iam_role.reader.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

data "archive_file" "probe" {
  type        = "zip"
  source_file = "${path.module}/../app/probe.py"
  output_path = "${path.module}/.build/probe.zip"
}

resource "aws_cloudwatch_log_group" "reader" {
  name              = "/aws/lambda/${local.name}-claims-reader"
  retention_in_days = 7
}

# The claims reader: reads an archive record over the hybrid link, once or once a second for the stress test.
resource "aws_lambda_function" "reader" {
  function_name    = "${local.name}-claims-reader"
  role             = aws_iam_role.reader.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "probe.handler"
  filename         = data.archive_file.probe.output_path
  source_code_hash = data.archive_file.probe.output_base64sha256
  timeout          = 300
  memory_size      = 128

  vpc_config {
    subnet_ids         = aws_subnet.claims[*].id
    security_group_ids = [aws_security_group.reader.id]
  }

  environment {
    variables = { ARCHIVE_HOST = "archive.halcyon.internal", ARCHIVE_PORT = "8080" }
  }

  depends_on = [aws_iam_role_policy_attachment.reader_vpc, aws_cloudwatch_log_group.reader]
}
