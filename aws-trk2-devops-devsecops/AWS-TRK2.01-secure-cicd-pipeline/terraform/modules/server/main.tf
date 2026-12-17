# One small server running the claims API, with the CodeDeploy agent and the
# SSM agent. No inbound ports: deployments are pulled by the agent, and checks
# run through Systems Manager.
terraform {
  required_providers {
    aws = { source = "hashicorp/aws" }
  }
}

variable "name" { type = string }
variable "stage" { type = string }
variable "cidr" { type = string }
variable "instance_type" { type = string }
variable "artifact_bucket_arn" { type = string }
variable "artifact_key_arn" { type = string }

data "aws_region" "this" {}
data "aws_availability_zones" "up" { state = "available" }
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_vpc" "this" {
  cidr_block           = var.cidr
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name}-${var.stage}" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-${var.stage}" }
}

resource "aws_subnet" "this" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.cidr
  availability_zone       = data.aws_availability_zones.up.names[0]
  map_public_ip_on_launch = true
  tags                    = { Name = "${var.name}-${var.stage}" }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.name}-${var.stage}" }
}

resource "aws_route_table_association" "this" {
  subnet_id      = aws_subnet.this.id
  route_table_id = aws_route_table.this.id
}

resource "aws_security_group" "this" {
  name        = "${var.name}-${var.stage}-server"
  description = "No inbound; outbound HTTPS for the agents"
  vpc_id      = aws_vpc.this.id
  egress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Amazon Linux package mirrors"
  }
}

resource "aws_iam_role" "this" {
  name = "${var.name}-${var.stage}-server"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.this.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# The agent downloads revisions from the artifact bucket (in the tooling
# account) and needs the key to decrypt them. Nothing else.
resource "aws_iam_role_policy" "artifacts" {
  name = "read-artifacts"
  role = aws_iam_role.this.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "${var.artifact_bucket_arn}/*" },
      { Effect = "Allow", Action = ["s3:ListBucket", "s3:GetBucketLocation"], Resource = var.artifact_bucket_arn },
      { Effect = "Allow", Action = ["kms:Decrypt", "kms:DescribeKey"], Resource = var.artifact_key_arn },
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = "arn:aws:s3:::aws-codedeploy-${data.aws_region.this.region}/*" },
    ]
  })
}

resource "aws_iam_instance_profile" "this" {
  name = "${var.name}-${var.stage}-server"
  role = aws_iam_role.this.name
}

resource "aws_instance" "this" {
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.this.id
  vpc_security_group_ids = [aws_security_group.this.id]
  iam_instance_profile   = aws_iam_instance_profile.this.name
  metadata_options {
    http_tokens = "required"
  }
  user_data_replace_on_change = true
  user_data                   = <<-EOT
    #!/bin/bash
    set -e
    # 1 GB of swap so the package manager isn't killed on a small instance
    fallocate -l 1G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
    dnf install -y ruby wget
    cd /tmp
    wget -q https://aws-codedeploy-${data.aws_region.this.region}.s3.${data.aws_region.this.region}.amazonaws.com/latest/install
    chmod +x ./install
    ./install auto
    systemctl enable --now codedeploy-agent
  EOT
  tags                        = { Name = "${var.name}-${var.stage}", Stage = var.stage }
  depends_on                  = [aws_route_table_association.this, aws_iam_role_policy.artifacts]
}

resource "aws_iam_role" "codedeploy" {
  name = "${var.name}-${var.stage}-codedeploy"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "codedeploy.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "codedeploy" {
  role       = aws_iam_role.codedeploy.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSCodeDeployRole"
}

resource "aws_codedeploy_app" "this" {
  name             = "${var.name}-claims-api"
  compute_platform = "Server"
}

resource "aws_codedeploy_deployment_group" "this" {
  app_name               = aws_codedeploy_app.this.name
  deployment_group_name  = var.stage
  service_role_arn       = aws_iam_role.codedeploy.arn
  deployment_config_name = "CodeDeployDefault.AllAtOnce"
  ec2_tag_set {
    ec2_tag_filter {
      key   = "Name"
      type  = "KEY_AND_VALUE"
      value = "${var.name}-${var.stage}"
    }
  }
  auto_rollback_configuration {
    enabled = true
    events  = ["DEPLOYMENT_FAILURE"]
  }
}

output "instance_id" { value = aws_instance.this.id }
output "instance_role_arn" { value = aws_iam_role.this.arn }
output "app_name" { value = aws_codedeploy_app.this.name }
output "app_arn" { value = aws_codedeploy_app.this.arn }
output "group_name" { value = aws_codedeploy_deployment_group.this.deployment_group_name }
output "group_arn" { value = aws_codedeploy_deployment_group.this.arn }
