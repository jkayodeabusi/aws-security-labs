# Safe self-service: a pre-approved product a team launches on its own, in the development account.
data "aws_caller_identity" "dev" {
  provider = aws.dev
}

resource "aws_s3_bucket" "catalog" {
  provider      = aws.dev
  bucket        = "halcyon-trk202-catalog-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "catalog" {
  provider                = aws.dev
  bucket                  = aws_s3_bucket.catalog.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "product" {
  provider = aws.dev
  bucket   = aws_s3_bucket.catalog.id
  key      = "products/claims-worker-network/v1.yaml"
  source   = "${path.module}/../catalog/claims-worker-network.yaml"
  etag     = filemd5("${path.module}/../catalog/claims-worker-network.yaml")
}

resource "aws_servicecatalog_portfolio" "blocks" {
  provider      = aws.dev
  name          = "Halcyon approved building blocks"
  description   = "AWS-TRK2.02: products that already pass Halcyon's rules"
  provider_name = "Halcyon Cloud Governance"
}

resource "aws_servicecatalog_product" "network" {
  provider    = aws.dev
  name        = "Claims worker network"
  owner       = "Halcyon Cloud Governance"
  type        = "CLOUD_FORMATION_TEMPLATE"
  description = "A private VPC and security group; admin access only from an office range"
  provisioning_artifact_parameters {
    name                        = "v1"
    template_url                = "https://${aws_s3_bucket.catalog.bucket_regional_domain_name}/${aws_s3_object.product.key}"
    type                        = "CLOUD_FORMATION_TEMPLATE"
    disable_template_validation = false
  }
}

resource "aws_servicecatalog_product_portfolio_association" "network" {
  provider     = aws.dev
  portfolio_id = aws_servicecatalog_portfolio.blocks.id
  product_id   = aws_servicecatalog_product.network.id
}

# The launch role does the building, so the team needs no EC2 permissions of its own.
resource "aws_iam_role" "launch" {
  provider = aws.dev
  name     = "halcyon-trk202-catalog-launch"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "servicecatalog.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "launch" {
  provider = aws.dev
  role     = aws_iam_role.launch.id
  name     = "launch-claims-worker-network"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "Stacks"
        Effect   = "Allow"
        Action   = ["cloudformation:CreateStack", "cloudformation:DeleteStack", "cloudformation:DescribeStackEvents", "cloudformation:DescribeStacks", "cloudformation:GetTemplateSummary", "cloudformation:SetStackPolicy", "cloudformation:ValidateTemplate", "cloudformation:UpdateStack", "cloudformation:TagResource", "cloudformation:UntagResource"]
        Resource = "*"
      },
      {
        Sid      = "Template"
        Effect   = "Allow"
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.catalog.arn}/*"
      },
      {
        # Service Catalog keeps its own copy of each product version, tagged for provisioning.
        Sid       = "ServiceCatalogTemplateCopy"
        Effect    = "Allow"
        Action    = "s3:GetObject"
        Resource  = "*"
        Condition = { StringEquals = { "s3:ExistingObjectTag/servicecatalog:provisioning" = "true" } }
      },
      {
        Sid      = "Network"
        Effect   = "Allow"
        Action   = ["ec2:*Vpc*", "ec2:*SecurityGroup*", "ec2:Describe*", "ec2:CreateTags", "ec2:DeleteTags"]
        Resource = "*"
      }
    ]
  })
}

resource "aws_servicecatalog_constraint" "launch" {
  provider     = aws.dev
  portfolio_id = aws_servicecatalog_portfolio.blocks.id
  product_id   = aws_servicecatalog_product.network.id
  type         = "LAUNCH"
  description  = "Launch with the catalog role"
  parameters   = jsonencode({ RoleArn = aws_iam_role.launch.arn })
  depends_on   = [aws_servicecatalog_product_portfolio_association.network, aws_iam_role_policy.launch]
}

# The fence: the admin range must be one of Halcyon's offices. Checked before any stack is created.
resource "aws_servicecatalog_constraint" "fence" {
  provider     = aws.dev
  portfolio_id = aws_servicecatalog_portfolio.blocks.id
  product_id   = aws_servicecatalog_product.network.id
  type         = "TEMPLATE"
  description  = "Admin access only from Halcyon office ranges"
  parameters = jsonencode({
    Rules = {
      AdminFromHalcyonOffices = {
        Assertions = [{
          Assert            = { "Fn::Contains" = [var.admin_cidrs, { Ref = "AdminCidr" }] }
          AssertDescription = "Admin access is allowed only from a Halcyon office range: ${join(", ", var.admin_cidrs)}"
        }]
      }
    }
  })
  depends_on = [aws_servicecatalog_product_portfolio_association.network]
}

# Teams (the developer role from the baseline) can see and launch the portfolio.
resource "aws_servicecatalog_principal_portfolio_association" "developers" {
  provider       = aws.dev
  portfolio_id   = aws_servicecatalog_portfolio.blocks.id
  principal_arn  = local.developer_role_arn
  principal_type = "IAM"
  depends_on     = [aws_cloudformation_stack_set_instance.workloads]
}
