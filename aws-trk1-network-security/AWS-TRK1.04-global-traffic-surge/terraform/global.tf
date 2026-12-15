# ---------------------------------------------------------------------------
# The global front door: Route 53 (latency records + health checks, DNSSEC) and CloudFront (the web app).
# ---------------------------------------------------------------------------
resource "aws_route53_zone" "hailwatch" {
  name          = var.zone_name
  comment       = "HailWatch lab zone (fictional): queried at its own name servers"
  force_destroy = true
}

locals {
  regions = merge(
    { a = { region = "us-east-1", host = module.region_a.api_host } },
    var.enable_second_region ? { b = { region = "us-west-2", host = module.region_b[0].api_host } } : {}
  )
}

# Route 53 health checkers call each Region's API health route from around the world.
resource "aws_route53_health_check" "api" {
  for_each          = local.regions
  type              = "HTTPS"
  fqdn              = each.value.host
  port              = 443
  resource_path     = "/prod/v1/health"
  request_interval  = 10 # fast checks: failover sooner (and a few cents more a month)
  failure_threshold = 2
  tags              = { Name = "${local.name}-api-${each.key}" }
}

# api.<zone>: latency routing, and an unhealthy Region drops out of the answers.
resource "aws_route53_record" "api" {
  for_each        = local.regions
  zone_id         = aws_route53_zone.hailwatch.zone_id
  name            = "api.${var.zone_name}"
  type            = "CNAME"
  ttl             = 30 # resolvers cache the answer this long: the DNS failover floor
  set_identifier  = each.value.region
  health_check_id = aws_route53_health_check.api[each.key].id
  records         = [each.value.host]
  latency_routing_policy { region = each.value.region }
}

# ---------------------------------------------------------------- DNSSEC (signed zone)
resource "aws_kms_key" "dnssec" {
  count                    = var.enable_dnssec ? 1 : 0
  description              = "HailWatch lab: Route 53 DNSSEC key-signing key"
  customer_master_key_spec = "ECC_NIST_P256"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 7
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "Route53DNSSEC"
        Effect    = "Allow"
        Principal = { Service = "dnssec-route53.amazonaws.com" }
        Action    = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"]
        Resource  = "*"
        Condition = { StringEquals = { "aws:SourceAccount" = local.account }, ArnLike = { "aws:SourceArn" = "arn:${data.aws_partition.p.partition}:route53:::hostedzone/*" } }
      },
      {
        Sid       = "Route53DNSSECGrant"
        Effect    = "Allow"
        Principal = { Service = "dnssec-route53.amazonaws.com" }
        Action    = "kms:CreateGrant"
        Resource  = "*"
        Condition = { Bool = { "kms:GrantIsForAWSResource" = "true" } }
      },
      {
        Sid       = "AccountAdmins"
        Effect    = "Allow"
        Principal = { AWS = "arn:${data.aws_partition.p.partition}:iam::${local.account}:root" }
        Action    = "kms:*"
        Resource  = "*"
      }
    ]
  })
}

resource "aws_route53_key_signing_key" "hailwatch" {
  count                      = var.enable_dnssec ? 1 : 0
  hosted_zone_id             = aws_route53_zone.hailwatch.id
  key_management_service_arn = aws_kms_key.dnssec[0].arn
  name                       = "hailwatch_ksk"
}

resource "aws_route53_hosted_zone_dnssec" "hailwatch" {
  count          = var.enable_dnssec ? 1 : 0
  hosted_zone_id = aws_route53_key_signing_key.hailwatch[0].hosted_zone_id
  depends_on     = [aws_route53_key_signing_key.hailwatch]
}

# ---------------------------------------------------------------- CloudFront: the web app from the edge
resource "aws_s3_bucket" "web" {
  bucket        = "${local.name}-web-${local.suffix}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "web" {
  bucket                  = aws_s3_bucket.web.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "web" {
  for_each     = fileset("${path.module}/../app/web", "*")
  bucket       = aws_s3_bucket.web.id
  key          = each.value
  source       = "${path.module}/../app/web/${each.value}"
  etag         = filemd5("${path.module}/../app/web/${each.value}")
  content_type = endswith(each.value, ".html") ? "text/html" : "application/octet-stream"
}

resource "aws_cloudfront_origin_access_control" "web" {
  name                              = "${local.name}-web"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "optimized" { name = "Managed-CachingOptimized" }

resource "aws_cloudfront_distribution" "web" {
  enabled             = true
  comment             = "HailWatch web app (lab)"
  default_root_object = "index.html"
  price_class         = "PriceClass_100"

  origin {
    origin_id                = "web"
    domain_name              = aws_s3_bucket.web.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.web.id
  }

  default_cache_behavior {
    target_origin_id       = "web"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
    compress               = true
  }

  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate { cloudfront_default_certificate = true } # custom domain + ACM: see console-guide.md
}

resource "aws_s3_bucket_policy" "web" {
  bucket = aws_s3_bucket.web.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "CloudFrontOnly"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.web.arn}/*"
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.web.arn } }
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.web]
}

resource "aws_route53_record" "app" {
  zone_id = aws_route53_zone.hailwatch.zone_id
  name    = "app.${var.zone_name}"
  type    = "A"
  alias {
    name                   = aws_cloudfront_distribution.web.domain_name
    zone_id                = aws_cloudfront_distribution.web.hosted_zone_id
    evaluate_target_health = false
  }
}
