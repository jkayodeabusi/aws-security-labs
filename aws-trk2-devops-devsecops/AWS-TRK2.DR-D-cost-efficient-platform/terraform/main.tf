terraform {
  required_version = ">= 1.9"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 6.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.4" }
  }
}

provider "aws" {
  region = "us-east-1" # billing data lives here
  default_tags { tags = { Project = "halcyon-mutual", Episode = "AWS-TRK2.DR-D", ManagedBy = "terraform" } }
}

locals {
  name    = "halcyon-trk2drd"
  account = data.aws_caller_identity.me.account_id
}

data "aws_caller_identity" "me" {}
data "aws_partition" "this" {}

# ---- The golden path: every service in this map gets its tags, its budget, its log limit and its hours from one module.
module "service" {
  source     = "./service"
  for_each   = var.services
  name       = "${local.name}-${each.key}"
  settings   = each.value
  subnets    = aws_subnet.public[*].id
  sg         = aws_security_group.out.id
  cluster    = aws_ecs_cluster.this.name
  code       = "${path.module}/../app/score.py"
  alerts     = aws_sns_topic.money.arn
  depends_on = [aws_sns_topic_policy.money]
}

resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_ecs_cluster_capacity_providers" "this" {
  cluster_name       = aws_ecs_cluster.this.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
}

# A small network without a NAT gateway: this lab's tasks only need to pull a public image and write logs.
resource "aws_vpc" "this" {
  cidr_block           = "10.71.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = local.name }
}

data "aws_availability_zones" "up" { state = "available" }

resource "aws_subnet" "public" {
  count             = 2
  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.71.${count.index}.0/24"
  availability_zone = data.aws_availability_zones.up.names[count.index]
  tags              = { Name = "${local.name}-public-${count.index}" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = local.name }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${local.name}-public" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "out" {
  name        = "${local.name}-out"
  description = "Nothing comes in"
  vpc_id      = aws_vpc.this.id
  egress {
    description = "Pull the image, write logs"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

output "name" { value = local.name }
output "cluster" { value = aws_ecs_cluster.this.name }
output "services" { value = { for k, s in module.service : k => s.info } }
output "queue" { value = aws_sqs_queue.money.url }
output "profiles" { value = { for k, p in aws_bedrock_inference_profile.team : k => p.arn } }
output "budget" { value = aws_budgets_budget.platform.name }
output "cost_category" { value = aws_ce_cost_category.platform.arn }
