# Three callers in the claims VPC, one per IAM role. Same code, different identity, so the auth policies can be
# tested from the inside: the claims app, the AI claims agent (its tool runtime) and a developer.

locals {
  callers = {
    claims_app = "the claims app"
    agent      = "the AI claims agent"
    developer  = "a developer"
  }
}

data "archive_file" "caller" {
  type        = "zip"
  source_file = "${path.module}/../app/caller.py"
  output_path = "${path.module}/build/caller.zip"
}

resource "aws_iam_role" "caller" {
  for_each = local.callers
  name     = "${var.name_prefix}-${replace(each.key, "_", "-")}"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
  tags = { Purpose = each.value }
}

resource "aws_iam_role_policy_attachment" "caller_vpc" {
  for_each   = local.callers
  role       = aws_iam_role.caller[each.key].name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

# Identity-based side of Lattice auth: the role must also be allowed to invoke Lattice services.
resource "aws_iam_role_policy" "caller_invoke" {
  for_each = local.callers
  name     = "invoke-lattice"
  role     = aws_iam_role.caller[each.key].id
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "vpc-lattice-svcs:Invoke", Resource = "*" }]
  })
}

resource "aws_security_group" "caller" {
  name        = "${var.name_prefix}-caller"
  description = "Callers: HTTPS to VPC Lattice, 8080 to the group"
  vpc_id      = aws_vpc.this["claims"].id
  tags        = { Name = "${var.name_prefix}-caller" }
}

resource "aws_vpc_security_group_egress_rule" "caller_lattice" {
  security_group_id = aws_security_group.caller.id
  prefix_list_id    = data.aws_ec2_managed_prefix_list.lattice.id
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  description       = "VPC Lattice"
}

resource "aws_vpc_security_group_egress_rule" "caller_group" {
  security_group_id = aws_security_group.caller.id
  cidr_ipv4         = local.group_supernet
  from_port         = 8080
  to_port           = 8080
  ip_protocol       = "tcp"
  description       = "group servers over the Transit Gateway"
}

resource "aws_lambda_function" "caller" {
  for_each         = local.callers
  function_name    = "${var.name_prefix}-${replace(each.key, "_", "-")}"
  role             = aws_iam_role.caller[each.key].arn
  runtime          = "python3.12"
  architectures    = ["arm64"]
  handler          = "caller.handler"
  filename         = data.archive_file.caller.output_path
  source_code_hash = data.archive_file.caller.output_base64sha256
  timeout          = 30
  environment { variables = { CALLER_ROLE = each.key } }
  vpc_config {
    subnet_ids         = [for i, _ in local.azs : aws_subnet.this["claims-${i}"].id]
    security_group_ids = [aws_security_group.caller.id]
  }
  depends_on = [aws_iam_role_policy_attachment.caller_vpc]
}
