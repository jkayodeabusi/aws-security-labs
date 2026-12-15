# ---------------------------------------------------------------------------
# The only doors out of the VPC: one gateway endpoint (S3) and interface endpoints (PrivateLink) to Bedrock.
# Each door has a policy: it says WHAT may pass through it, on top of what IAM allows WHO to do.
# ---------------------------------------------------------------------------
locals {
  create_runtime_endpoint = !var.legacy_open_egress
  create_agent_endpoint   = !var.legacy_open_egress && !var.break_remove_agent_endpoint

  principal_account_condition = {
    StringEquals = { "aws:PrincipalAccount" = local.account }
  }

  agent_runtime_policy = var.strict_endpoint_policies ? jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "QueryOnlyHalcyonClaimsKB"
        Effect    = "Allow"
        Principal = "*"
        Action    = ["bedrock:Retrieve"]
        Resource  = [aws_bedrockagent_knowledge_base.claims.arn]
        Condition = local.principal_account_condition
      },
      {
        Sid       = "RetrieveAndGenerate" # this action has no resource type, so the KB is enforced above and by IAM
        Effect    = "Allow"
        Principal = "*"
        Action    = ["bedrock:RetrieveAndGenerate"]
        Resource  = "*"
        Condition = local.principal_account_condition
      },
      {
        Sid       = "ApprovedGenerationModelOnly"
        Effect    = "Allow"
        Principal = "*"
        Action    = ["bedrock:InvokeModel", "bedrock:GetInferenceProfile"]
        Resource  = local.model_resource_arns
        Condition = local.principal_account_condition
      }
    ]
    }) : jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Sid = "OwnAccountOnly", Effect = "Allow", Principal = "*", Action = "*", Resource = "*", Condition = local.principal_account_condition }]
  })

  runtime_policy = var.strict_endpoint_policies ? jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "ApprovedModelsOnly"
      Effect    = "Allow"
      Principal = "*"
      Action    = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream", "bedrock:GetInferenceProfile"]
      Resource  = concat(local.model_resource_arns, [local.embedding_model_arn])
      Condition = local.principal_account_condition
    }]
    }) : jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Sid = "OwnAccountOnly", Effect = "Allow", Principal = "*", Action = "*", Resource = "*", Condition = local.principal_account_condition }]
  })

  s3_statements = concat(
    [{
      Sid       = "HalcyonClaimsBucketOnly"
      Effect    = "Allow"
      Principal = "*"
      Action    = ["s3:GetObject", "s3:ListBucket"]
      Resource  = [aws_s3_bucket.claims_docs.arn, "${aws_s3_bucket.claims_docs.arn}/*"]
      Condition = local.principal_account_condition
    }],
    var.enable_traffic_mirroring ? [{
      Sid       = "AmazonLinux2023PackageRepos" # lets the sensor install tcpdump with no internet
      Effect    = "Allow"
      Principal = "*"
      Action    = ["s3:GetObject"]
      Resource  = ["arn:${local.partition}:s3:::al2023-repos-${var.region}-*/*"]
    }] : []
  )
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.halcyon.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.app.id]
  policy            = jsonencode({ Version = "2012-10-17", Statement = local.s3_statements })
  tags              = { Name = "${local.name}-s3-gateway" }
}

resource "aws_vpc_endpoint" "bedrock_agent_runtime" {
  count               = local.create_agent_endpoint ? 1 : 0
  vpc_id              = aws_vpc.halcyon.id
  service_name        = "com.amazonaws.${var.region}.bedrock-agent-runtime"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = aws_subnet.endpoints[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  policy              = local.agent_runtime_policy
  tags                = { Name = "${local.name}-bedrock-agent-runtime" }
}

resource "aws_vpc_endpoint" "bedrock_runtime" {
  count               = local.create_runtime_endpoint ? 1 : 0
  vpc_id              = aws_vpc.halcyon.id
  service_name        = "com.amazonaws.${var.region}.bedrock-runtime"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = aws_subnet.endpoints[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  policy              = local.runtime_policy
  tags                = { Name = "${local.name}-bedrock-runtime" }
}

# Session Manager needs these three when the EC2 mirroring instances exist (no SSH, no internet).
resource "aws_vpc_endpoint" "ssm" {
  for_each            = var.enable_traffic_mirroring ? toset(["ssm", "ssmmessages", "ec2messages"]) : toset([])
  vpc_id              = aws_vpc.halcyon.id
  service_name        = "com.amazonaws.${var.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = aws_subnet.endpoints[*].id
  security_group_ids  = [aws_security_group.endpoints.id]
  tags                = { Name = "${local.name}-${each.key}" }
}
