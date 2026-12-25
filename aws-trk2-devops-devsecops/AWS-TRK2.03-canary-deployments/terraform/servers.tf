# Servers: EC2 Image Builder makes the golden image, and an Auto Scaling instance refresh rolls it out one server first.
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  unit = <<-EOT
    [Unit]
    Description=Halcyon estimate service
    After=network-online.target
    [Service]
    EnvironmentFile=/etc/estimate.env
    ExecStart=/usr/bin/python3 /opt/estimate/estimate.py
    DynamicUser=yes
    Restart=always
    [Install]
    WantedBy=multi-user.target
  EOT

  install = <<-EOT
    mkdir -p /opt/estimate
    echo '${base64encode(file("${path.module}/../app/estimate.py"))}' | base64 -d > /opt/estimate/estimate.py
    echo '${base64encode(local.unit)}' | base64 -d > /etc/systemd/system/estimate.service
    chmod 644 /opt/estimate/estimate.py /etc/systemd/system/estimate.service
  EOT
}

resource "aws_iam_role" "server" {
  name               = "${local.name}-server"
  assume_role_policy = data.aws_iam_policy_document.assume["ec2"].json
}

resource "aws_iam_role_policy_attachment" "server" {
  role       = aws_iam_role.server.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "server" {
  name = "${local.name}-server"
  role = aws_iam_role.server.name
}

resource "aws_launch_template" "server" {
  name                   = "${local.name}-server"
  image_id               = nonsensitive(data.aws_ssm_parameter.al2023.value)
  instance_type          = "t3.micro"
  update_default_version = false
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile { name = aws_iam_instance_profile.server.name }
  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }
  # Release 1.0.0 installs the app at boot. From 2.0.0 the app is already in the golden image.
  user_data = base64encode(join("\n", ["#!/bin/bash", local.install,
  "printf 'RELEASE=1.0.0\\nBREAK=0\\nPORT=8000\\n' > /etc/estimate.env", "systemctl daemon-reload", "systemctl enable --now estimate"]))
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${local.name}-server", Episode = "AWS-TRK2.03" }
  }
  lifecycle {
    ignore_changes = [image_id]
  }
}

resource "aws_lb_target_group" "servers" {
  name                 = "${local.name}-servers"
  port                 = 8000
  protocol             = "HTTP"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 10
  health_check {
    path                = "/health"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "servers" {
  load_balancer_arn = aws_lb.this.arn
  port              = 8080
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.servers.arn
  }
}

resource "aws_autoscaling_group" "servers" {
  name                      = "${local.name}-servers"
  min_size                  = var.server_count
  max_size                  = var.server_count + 1
  desired_capacity          = var.server_count
  vpc_zone_identifier       = aws_subnet.public[*].id
  target_group_arns         = [aws_lb_target_group.servers.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 90
  launch_template {
    id      = aws_launch_template.server.id
    version = aws_launch_template.server.latest_version # a number: rollback isn't available with $Latest
  }
  lifecycle {
    ignore_changes = [launch_template] # releases change it through an instance refresh
  }
}

resource "aws_cloudwatch_metric_alarm" "servers" {
  alarm_name          = "${local.name}-servers-5xx"
  alarm_description   = "Customers are getting errors from the servers"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  dimensions          = { LoadBalancer = aws_lb.this.arn_suffix, TargetGroup = aws_lb_target_group.servers.arn_suffix }
}

# ---- the golden image
resource "aws_iam_role" "image_builder" {
  name               = "${local.name}-image-builder"
  assume_role_policy = data.aws_iam_policy_document.assume["ec2"].json
}

resource "aws_iam_role_policy_attachment" "image_builder" {
  for_each   = toset(["AmazonSSMManagedInstanceCore", "EC2InstanceProfileForImageBuilder"])
  role       = aws_iam_role.image_builder.name
  policy_arn = "arn:aws:iam::aws:policy/${each.key}"
}

resource "aws_iam_instance_profile" "image_builder" {
  name = "${local.name}-image-builder"
  role = aws_iam_role.image_builder.name
}

resource "aws_imagebuilder_component" "app" {
  name     = "${local.name}-estimate"
  platform = "Linux"
  version  = "1.0.1"
  data = yamlencode({
    name          = "estimate-service"
    schemaVersion = "1.0"
    phases = [
      { name = "build", steps = [{ name = "Install", action = "ExecuteBash", inputs = { commands = [local.install, "systemctl daemon-reload"] } }] },
      { name = "test", steps = [{ name = "ServesAnEstimate", action = "ExecuteBash", inputs = { commands = [
        "set -e",
        # Detach the output and stop the app afterwards. A process left holding the output keeps the test step running until it times out.
        "PORT=8999 RELEASE=image-test nohup python3 /opt/estimate/estimate.py > /tmp/test.log 2>&1 < /dev/null & echo $! > /tmp/test.pid; sleep 3",
        "curl -sf 'http://localhost:8999/estimate?claim=CLM-1234&damage=hail' | grep 1850",
        "kill $(cat /tmp/test.pid)",
      ] } }] },
    ]
  })
  lifecycle { create_before_destroy = true }
}

resource "aws_imagebuilder_image_recipe" "golden" {
  name         = "${local.name}-golden"
  version      = "1.0.1"
  parent_image = "arn:aws:imagebuilder:${var.region}:aws:image/amazon-linux-2023-x86/x.x.x"
  component { component_arn = "arn:aws:imagebuilder:${var.region}:aws:component/update-linux/x.x.x" }
  component { component_arn = aws_imagebuilder_component.app.arn }
  lifecycle { create_before_destroy = true }
}

resource "aws_imagebuilder_infrastructure_configuration" "golden" {
  name                          = local.name
  instance_profile_name         = aws_iam_instance_profile.image_builder.name
  instance_types                = ["t3.small"]
  subnet_id                     = aws_subnet.public[0].id
  security_group_ids            = [aws_security_group.app.id]
  terminate_instance_on_failure = true
  instance_metadata_options { http_tokens = "required" }
}

resource "aws_imagebuilder_distribution_configuration" "golden" {
  name = local.name
  distribution {
    region = var.region
    ami_distribution_configuration {
      name     = "${local.name}-golden-{{ imagebuilder:buildDate }}"
      ami_tags = { Episode = "AWS-TRK2.03", Name = "${local.name}-golden" }
    }
  }
}

resource "aws_imagebuilder_image_pipeline" "golden" {
  name                             = "${local.name}-golden"
  image_recipe_arn                 = aws_imagebuilder_image_recipe.golden.arn
  infrastructure_configuration_arn = aws_imagebuilder_infrastructure_configuration.golden.arn
  distribution_configuration_arn   = aws_imagebuilder_distribution_configuration.golden.arn
  image_tests_configuration {
    image_tests_enabled = true
    timeout_minutes     = 60
  }
  depends_on = [aws_iam_role_policy_attachment.image_builder]
}
