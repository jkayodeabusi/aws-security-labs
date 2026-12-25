# One Region of the claims service: a network, a load balancer and a group of servers in three zones.
variable "name" { type = string }
variable "region" { type = string }
variable "cidr" { type = string }
variable "servers" { type = number }
variable "table" { type = string }
variable "profile" { type = string }
variable "allowed_cidr" { type = string }

terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}

data "aws_availability_zones" "up" {
  region = var.region
  state  = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_ssm_parameter" "ami" {
  region = var.region
  name   = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_vpc" "this" {
  region               = var.region
  cidr_block           = var.cidr
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

resource "aws_subnet" "this" {
  count                   = 3
  region                  = var.region
  vpc_id                  = aws_vpc.this.id
  cidr_block              = cidrsubnet(var.cidr, 8, count.index)
  availability_zone       = data.aws_availability_zones.up.names[count.index]
  map_public_ip_on_launch = true # only to fetch packages: nothing may come in except from the load balancer
  tags                    = { Name = "${var.name}-${data.aws_availability_zones.up.names[count.index]}", Zone = "zone-${count.index}" }
}

resource "aws_internet_gateway" "this" {
  region = var.region
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

resource "aws_route_table" "this" {
  region = var.region
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = var.name }
}

resource "aws_route_table_association" "this" {
  count          = 3
  region         = var.region
  subnet_id      = aws_subnet.this[count.index].id
  route_table_id = aws_route_table.this.id
}

resource "aws_security_group" "alb" {
  region      = var.region
  name        = "${var.name}-alb"
  description = "Only your own address"
  vpc_id      = aws_vpc.this.id
  ingress {
    description = "You"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }
  egress {
    description = "The servers"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [var.cidr]
  }
}

resource "aws_security_group" "app" {
  region      = var.region
  name        = "${var.name}-app"
  description = "Only the load balancer"
  vpc_id      = aws_vpc.this.id
  ingress {
    description     = "The load balancer"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }
  egress {
    description = "AWS services and packages"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_lb" "this" {
  region             = var.region
  name               = var.name
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.this[*].id
  enable_zonal_shift = true # lets ARC take one zone out
}

resource "aws_lb_target_group" "this" {
  region               = var.region
  name                 = var.name
  port                 = 8080
  protocol             = "HTTP"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 10
  health_check {
    path                = "/health"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "this" {
  region            = var.region
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP" # a lab without a domain of its own. In production: HTTPS, and a certificate in each Region
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }
}

resource "aws_launch_template" "this" {
  region        = var.region
  name          = var.name
  image_id      = data.aws_ssm_parameter.ami.value
  instance_type = "t4g.micro"
  iam_instance_profile { name = var.profile }
  vpc_security_group_ids = [aws_security_group.app.id]
  metadata_options {
    http_tokens = "required"
  }
  block_device_mappings {
    device_name = "/dev/xvda"
    ebs { encrypted = true }
  }
  user_data = base64encode(<<-SH
    #!/bin/bash
    dnf install -y python3-boto3
    echo '${base64encode(file("${path.module}/../../app/server.py"))}' | base64 -d > /opt/server.py
    cat > /etc/systemd/system/claims.service <<'EOF'
    [Unit]
    After=network-online.target
    [Service]
    Environment=TABLE=${var.table}
    ExecStart=/usr/bin/python3 /opt/server.py
    Restart=always
    DynamicUser=yes
    [Install]
    WantedBy=multi-user.target
    EOF
    systemctl daemon-reload && systemctl enable --now claims
  SH
  )
  tag_specifications {
    resource_type = "instance"
    tags          = { Name = var.name, Episode = "AWS-TRK2.09", GameDay = var.name }
  }
}

resource "aws_autoscaling_group" "this" {
  region                    = var.region
  name                      = var.name
  min_size                  = var.servers
  desired_capacity          = var.servers
  max_size                  = 6
  vpc_zone_identifier       = aws_subnet.this[*].id
  target_group_arns         = [aws_lb_target_group.this.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 120
  launch_template {
    id      = aws_launch_template.this.id
    version = aws_launch_template.this.latest_version
  }
  tag {
    key                 = "GameDay"
    value               = var.name
    propagate_at_launch = false
  }
  lifecycle { ignore_changes = [desired_capacity, min_size] } # the recovery plan changes them
}

resource "aws_cloudwatch_metric_alarm" "errors" {
  region              = var.region
  alarm_name          = "${var.name}-errors"
  alarm_description   = "Customers get errors"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = aws_lb.this.arn_suffix }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
}

output "lb_arn" { value = aws_lb.this.arn }
output "lb_dns" { value = aws_lb.this.dns_name }
output "lb_zone" { value = aws_lb.this.zone_id }
output "asg_arn" { value = aws_autoscaling_group.this.arn }
output "asg" { value = aws_autoscaling_group.this.name }
output "tg_arn" { value = aws_lb_target_group.this.arn }
output "subnets" { value = aws_subnet.this[*].id }
output "subnet_arns" { value = aws_subnet.this[*].arn }
output "zones_used" { value = slice(data.aws_availability_zones.up.names, 0, 3) }
output "vpc" { value = aws_vpc.this.id }
output "cidr" { value = var.cidr }
output "alarm" { value = aws_cloudwatch_metric_alarm.errors.arn }
