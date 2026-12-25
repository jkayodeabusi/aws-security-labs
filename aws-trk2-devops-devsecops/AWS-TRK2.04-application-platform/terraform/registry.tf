# Amazon ECR: the only place the platform pulls images from.
locals {
  registry     = "${data.aws_caller_identity.me.account_id}.dkr.ecr.${var.region}.amazonaws.com"
  cache_prefix = "${local.name}-public"
  # Count tags, not images: a multi-platform tag is an index plus one untagged image per platform.
  keep_two = jsonencode({ rules = [{
    rulePriority = 1
    description  = "Keep the two newest tags"
    selection    = { tagStatus = "tagged", tagPatternList = ["*"], countType = "imageCountMoreThan", countNumber = 2 }
    action       = { type = "expire" }
    }, {
    rulePriority = 2
    description  = "Remove untagged leftovers after a day"
    selection    = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 1 }
    action       = { type = "expire" }
  }] })
}

resource "aws_ecr_repository" "own" {
  for_each             = toset(["claims", "inference"])
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE" # a tag that was tested can't be replaced later
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
}

resource "aws_ecr_lifecycle_policy" "own" {
  for_each   = aws_ecr_repository.own
  repository = each.value.name
  policy     = local.keep_two
}

# Public base images come through our own registry. The first pull creates the repository from the template.
resource "aws_ecr_pull_through_cache_rule" "public" {
  ecr_repository_prefix = local.cache_prefix
  upstream_registry_url = "public.ecr.aws"
}

resource "aws_ecr_repository_creation_template" "public" {
  prefix               = local.cache_prefix
  description          = "What every cached repository starts with"
  applied_for          = ["PULL_THROUGH_CACHE"]
  image_tag_mutability = "MUTABLE" # the cache refreshes a tag when the public one changes
  lifecycle_policy     = local.keep_two
}

# ---- CodeBuild builds the two images, so nobody needs Docker on a laptop
data "archive_file" "source" {
  type        = "zip"
  output_path = "${path.module}/.build/source.zip"
  source_dir  = "${path.module}/../app"
  excludes    = ["__pycache__", "receipts"]
}

resource "aws_s3_bucket" "data" {
  bucket        = "${local.name}-data-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "source" {
  bucket = aws_s3_bucket.data.id
  key    = "build/source.zip"
  source = data.archive_file.source.output_path
  etag   = data.archive_file.source.output_md5
}

resource "aws_iam_role" "build" {
  name               = "${local.name}-build"
  assume_role_policy = data.aws_iam_policy_document.assume["codebuild"].json
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "/aws/codebuild/${local.name}-images"
  retention_in_days = 1
}

resource "aws_iam_role_policy" "build" {
  name = "build-and-push"
  role = aws_iam_role.build.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = "ecr:GetAuthorizationToken", Resource = "*" },
    { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"],
    Resource = [for r in aws_ecr_repository.own : r.arn] },
    { Effect = "Allow", Action = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability", "ecr:BatchImportUpstreamImage", "ecr:CreateRepository"],
    Resource = "arn:aws:ecr:${var.region}:${data.aws_caller_identity.me.account_id}:repository/${local.cache_prefix}/*" },
    { Effect = "Allow", Action = ["s3:GetObject", "s3:GetObjectVersion"], Resource = "${aws_s3_bucket.data.arn}/build/*" },
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.build.arn}:*" },
  ] })
}

resource "aws_codebuild_project" "images" {
  name          = "${local.name}-images"
  service_role  = aws_iam_role.build.arn
  build_timeout = 20
  artifacts { type = "NO_ARTIFACTS" }
  environment {
    type            = "LINUX_CONTAINER"
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    privileged_mode = true # needed to run docker build
    environment_variable {
      name  = "REGISTRY"
      value = local.registry
    }
    environment_variable {
      name  = "NAME"
      value = local.name
    }
    environment_variable {
      name  = "TAG"
      value = "1.0.0"
    }
  }
  source {
    type      = "S3"
    location  = "${aws_s3_bucket.data.id}/${aws_s3_object.source.key}"
    buildspec = <<-EOT
      version: 0.2
      phases:
        pre_build:
          commands:
            - aws ecr get-login-password | docker login --username AWS --password-stdin $REGISTRY
        build:
          commands:
            - docker build --build-arg BASE=$REGISTRY/$NAME-public/docker/library/python:3.13-alpine -t $REGISTRY/$NAME/claims:$TAG claims
            - docker build -t $REGISTRY/$NAME/inference:$TAG inference
            - docker push $REGISTRY/$NAME/claims:$TAG
            - docker push $REGISTRY/$NAME/inference:$TAG
    EOT
  }
  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.build.name }
  }
}
