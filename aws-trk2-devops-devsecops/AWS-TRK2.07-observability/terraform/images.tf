# CodeBuild builds both images, so nobody needs Docker on a laptop. A tag is the hash of its folder: same files, same tag.
locals {
  tag = { for i in ["assistant", "model"] : i => substr(sha1(join("", concat([var.model_url], [for f in sort(fileset("${path.module}/../app/${i}", "*")) : filesha1("${path.module}/../app/${i}/${f}")]))), 0, 10) }
}

resource "aws_ecr_repository" "this" {
  for_each             = local.tag
  name                 = "${local.name}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true
  image_scanning_configuration { scan_on_push = true }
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

data "archive_file" "source" {
  type        = "zip"
  output_path = "${path.module}/.build/source.zip"
  source_dir  = "${path.module}/../app"
}

resource "aws_s3_object" "source" {
  bucket = aws_s3_bucket.data.id
  key    = "build/source.zip"
  source = data.archive_file.source.output_path
  etag   = data.archive_file.source.output_md5
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "/aws/codebuild/${local.name}"
  retention_in_days = 1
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
    location  = "${aws_s3_bucket.data.id}/${aws_s3_object.source.key}"
    buildspec = <<-EOT
      version: 0.2
      phases:
        build:
          commands:
            - aws ecr get-login-password | docker login --username AWS --password-stdin $${REPO%%/*}
            - if docker manifest inspect $REPO:$TAG >/dev/null 2>&1; then echo "already built"; else docker build -q --build-arg MODEL_URL=$MODEL_URL -t $REPO:$TAG $DIR && docker push -q $REPO:$TAG; fi
    EOT
  }
  logs_config {
    cloudwatch_logs { group_name = aws_cloudwatch_log_group.build.name }
  }
}

resource "terraform_data" "images" {
  for_each         = local.tag
  triggers_replace = each.value
  provisioner "local-exec" {
    command = "python ${path.module}/../scripts/build.py ${aws_codebuild_project.images.name} ${aws_ecr_repository.this[each.key].repository_url} ${each.value} ${each.key} ${var.model_url}"
  }
  depends_on = [aws_iam_role_policy.this, aws_s3_object.source]
}
