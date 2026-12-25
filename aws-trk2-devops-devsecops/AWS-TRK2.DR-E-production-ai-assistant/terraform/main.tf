terraform {
  required_version = ">= 1.9"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 6.0" }
    archive = { source = "hashicorp/archive", version = "~> 2.4" }
    random  = { source = "hashicorp/random", version = "~> 3.6" }
  }
}

provider "aws" {
  region = var.region
  default_tags { tags = { Project = "halcyon-mutual", Episode = "AWS-TRK2.DR-E", ManagedBy = "terraform" } }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "allowed_cidr" {
  description = "Your own public address, like 203.0.113.7/32. Nobody else can reach the lab."
  type        = string
}

variable "profiles" {
  description = "minimal = the demo. full = the one we'd defend. Both together = the benchmark."
  type        = set(string)
  default     = ["minimal", "full"]
  validation {
    condition     = length(var.profiles) > 0 && length(setsubtract(var.profiles, ["minimal", "full"])) == 0
    error_message = "profiles can hold minimal, full, or both."
  }
}

variable "routing" {
  description = "on = simple questions go to the small model. We measured it: faster, but wrong more often. So: off."
  type        = string
  default     = "off"
}

variable "cache_distance" {
  description = "How alike two questions must be to share an answer. 0 = identical."
  type        = number
  default     = 0.15
}

data "aws_caller_identity" "me" {}
data "aws_availability_zones" "up" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

resource "random_id" "suffix" { byte_length = 3 }

locals {
  name     = "halcyon-trk2dre"
  account  = data.aws_caller_identity.me.account_id
  registry = "${local.account}.dkr.ecr.${var.region}.amazonaws.com"
  full     = contains(var.profiles, "full")
  tag      = { for i in ["assistant", "model"] : i => substr(sha1(join("", [for f in sort(fileset("${path.module}/../app/${i}", "*")) : filesha1("${path.module}/../app/${i}/${f}")])), 0, 10) }
}

# ---- Images: built once by CodeBuild, scanned, and never overwritten
resource "aws_ecr_repository" "this" {
  for_each             = local.tag
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

resource "aws_s3_bucket" "source" {
  bucket        = "${local.name}-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "source" {
  bucket                  = aws_s3_bucket.source.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "archive_file" "source" {
  type        = "zip"
  source_dir  = "${path.module}/../app"
  output_path = "${path.module}/.build/app.zip"
}

resource "aws_s3_object" "source" {
  bucket = aws_s3_bucket.source.id
  key    = "build/app.zip"
  source = data.archive_file.source.output_path
  etag   = data.archive_file.source.output_md5
}

resource "aws_cloudwatch_log_group" "this" {
  for_each          = toset(["build", "minimal", "full"])
  name              = "/${local.name}/${each.key}"
  retention_in_days = 3
}

resource "aws_codebuild_project" "images" {
  name          = local.name
  service_role  = aws_iam_role.this["build"].arn
  build_timeout = 20
  artifacts { type = "NO_ARTIFACTS" }
  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = "BUILD_GENERAL1_MEDIUM"
    image           = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    privileged_mode = true # needed to run docker build
  }
  source {
    type      = "S3"
    location  = "${aws_s3_bucket.source.id}/${aws_s3_object.source.key}"
    buildspec = <<-EOT
      version: 0.2
      phases:
        build:
          commands:
            - aws ecr get-login-password | docker login --username AWS --password-stdin $${REPO%%/*}
            - if docker manifest inspect $REPO:$TAG >/dev/null 2>&1; then echo "already built"; else docker build -q -t $REPO:$TAG $DIR && docker push -q $REPO:$TAG; fi
    EOT
  }
  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.this["build"].name }
  }
}

resource "terraform_data" "images" {
  for_each         = local.tag
  triggers_replace = each.value
  provisioner "local-exec" {
    command = "python ${path.module}/../scripts/build.py ${aws_codebuild_project.images.name} ${aws_ecr_repository.this[each.key].repository_url} ${each.value} ${each.key}"
  }
  depends_on = [aws_iam_role_policy.this, aws_s3_object.source]
}

# ---- Who may do what
locals {
  roles = { execution = "ecs-tasks", minimal = "ecs-tasks", full = "ecs-tasks", build = "codebuild", fis = "fis" }
  repos = [for r in aws_ecr_repository.this : r.arn]
  policies = {
    execution = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"], Resource = local.repos },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = [for g in aws_cloudwatch_log_group.this : "${g.arn}:*"] },
    ]
    minimal = [{ Effect = "Deny", Action = "*", Resource = "*" }]
    full = [
      { Effect = "Allow", Action = "bedrock:ApplyGuardrail", Resource = try(aws_bedrock_guardrail.this[0].guardrail_arn, "arn:aws:bedrock:${var.region}:${local.account}:guardrail/none") },
      { Effect = "Allow", Action = ["s3vectors:QueryVectors", "s3vectors:GetVectors", "s3vectors:PutVectors"], Resource = try(aws_s3vectors_index.cache[0].index_arn, "arn:aws:s3vectors:${var.region}:${local.account}:bucket/none") },
    ]
    build = [
      { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"], Resource = local.repos },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "${aws_s3_bucket.source.arn}/build/*" },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.this["build"].arn}:*" },
    ]
    fis = [
      { Effect = "Allow", Action = ["ecs:StopTask", "ecs:DescribeTasks"], Resource = "arn:aws:ecs:${var.region}:${local.account}:task/${local.name}/*" },
      { Effect = "Allow", Action = ["ecs:ListTasks", "ecs:DescribeServices", "tag:GetResources"], Resource = "*" },
    ]
  }
}

resource "aws_iam_role" "this" {
  for_each           = local.roles
  name               = "${local.name}-${each.key}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "${each.value}.amazonaws.com" } }] })
}

resource "aws_iam_role_policy" "this" {
  for_each = local.roles
  name     = "only-this"
  role     = aws_iam_role.this[each.key].id
  policy   = jsonencode({ Version = "2012-10-17", Statement = local.policies[each.key] })
}
