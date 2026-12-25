# Elastic Beanstalk: the team brings a zip; Beanstalk runs the servers and splits the traffic during a deployment.
data "aws_elastic_beanstalk_solution_stack" "python" {
  most_recent = true
  name_regex  = "^64bit Amazon Linux 2023 (.*) running Python 3.13$"
}

data "archive_file" "bundle" {
  type        = "zip"
  output_path = "${path.module}/.build/estimate-1.0.0.zip"
  source {
    filename = "estimate.py"
    content  = file("${path.module}/../app/estimate.py")
  }
  source {
    filename = "Procfile"
    content  = "web: python estimate.py\n"
  }
  source {
    filename = "release.json"
    content  = jsonencode({ release = "1.0.0", break = 0 })
  }
}

resource "aws_s3_bucket" "bundles" {
  bucket        = "${local.name}-bundles-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "bundles" {
  bucket                  = aws_s3_bucket.bundles.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "bundle" {
  bucket = aws_s3_bucket.bundles.id
  key    = "estimate-1.0.0.zip"
  source = data.archive_file.bundle.output_path
  etag   = data.archive_file.bundle.output_md5
}

resource "aws_iam_role" "beanstalk" {
  name               = "${local.name}-beanstalk"
  assume_role_policy = data.aws_iam_policy_document.assume["elasticbeanstalk"].json
}

resource "aws_iam_role_policy_attachment" "beanstalk" {
  for_each   = toset(["service-role/AWSElasticBeanstalkEnhancedHealth", "AWSElasticBeanstalkManagedUpdatesCustomerRolePolicy"])
  role       = aws_iam_role.beanstalk.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_iam_role" "beanstalk_server" {
  name               = "${local.name}-beanstalk-server"
  assume_role_policy = data.aws_iam_policy_document.assume["ec2"].json
}

resource "aws_iam_role_policy_attachment" "beanstalk_server" {
  role       = aws_iam_role.beanstalk_server.name
  policy_arn = "arn:aws:iam::aws:policy/AWSElasticBeanstalkWebTier"
}

resource "aws_iam_instance_profile" "beanstalk_server" {
  name = "${local.name}-beanstalk-server"
  role = aws_iam_role.beanstalk_server.name
}

resource "aws_elastic_beanstalk_application" "this" {
  name        = "${local.name}-estimate"
  description = "Halcyon estimate service on Elastic Beanstalk"
}

resource "aws_elastic_beanstalk_application_version" "v1" {
  name        = "1.0.0"
  application = aws_elastic_beanstalk_application.this.name
  bucket      = aws_s3_bucket.bundles.id
  key         = aws_s3_object.bundle.key
}

locals {
  beanstalk_settings = [
    ["aws:ec2:vpc", "VPCId", aws_vpc.this.id],
    ["aws:ec2:vpc", "Subnets", join(",", sort(aws_subnet.public[*].id))],
    ["aws:ec2:vpc", "ELBSubnets", join(",", sort(aws_subnet.public[*].id))],
    ["aws:ec2:vpc", "AssociatePublicIpAddress", "true"],
    ["aws:autoscaling:launchconfiguration", "IamInstanceProfile", aws_iam_instance_profile.beanstalk_server.name],
    ["aws:autoscaling:launchconfiguration", "SecurityGroups", aws_security_group.app.id],
    ["aws:autoscaling:launchconfiguration", "DisableIMDSv1", "true"],
    ["aws:ec2:instances", "InstanceTypes", "t3.micro"],
    ["aws:autoscaling:asg", "MinSize", "1"],
    ["aws:autoscaling:asg", "MaxSize", "1"],
    ["aws:elasticbeanstalk:environment", "ServiceRole", aws_iam_role.beanstalk.name],
    ["aws:elasticbeanstalk:environment", "EnvironmentType", "LoadBalanced"],
    ["aws:elasticbeanstalk:environment", "LoadBalancerType", "application"],
    ["aws:elbv2:loadbalancer", "SecurityGroups", aws_security_group.alb.id],
    ["aws:elbv2:loadbalancer", "ManagedSecurityGroup", aws_security_group.alb.id],
    ["aws:elasticbeanstalk:environment:process:default", "HealthCheckPath", "/health"],
    ["aws:elasticbeanstalk:environment:process:default", "DeregistrationDelay", "10"],
    ["aws:elasticbeanstalk:healthreporting:system", "SystemType", "enhanced"],
    # The canary: 10% of requests go to a new set of servers for 5 minutes.
    ["aws:elasticbeanstalk:command", "DeploymentPolicy", "TrafficSplitting"],
    ["aws:elasticbeanstalk:trafficsplitting", "NewVersionPercent", "10"],
    ["aws:elasticbeanstalk:trafficsplitting", "EvaluationTime", "5"],
  ]
}

resource "aws_elastic_beanstalk_environment" "production" {
  name                = "${local.name}-production"
  application         = aws_elastic_beanstalk_application.this.name
  solution_stack_name = data.aws_elastic_beanstalk_solution_stack.python.name
  version_label       = aws_elastic_beanstalk_application_version.v1.name
  dynamic "setting" {
    for_each = local.beanstalk_settings
    content {
      namespace = setting.value[0]
      name      = setting.value[1]
      value     = setting.value[2]
    }
  }
  lifecycle {
    ignore_changes = [version_label, solution_stack_name]
  }
  depends_on = [aws_iam_role_policy_attachment.beanstalk, aws_iam_role_policy_attachment.beanstalk_server, aws_route_table_association.public]
}
