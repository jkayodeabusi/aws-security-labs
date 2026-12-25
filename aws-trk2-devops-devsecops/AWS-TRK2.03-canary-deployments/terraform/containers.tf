# Containers: Amazon ECS shifts the traffic itself (deployment strategy CANARY) and rolls back on the alarm.
resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_cloudwatch_log_group" "containers" {
  name              = "/halcyon/trk203/containers"
  retention_in_days = 1
}

resource "aws_iam_role" "execution" {
  name               = "${local.name}-ecs-execution"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs-tasks"].json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# ECS uses this role to change the listener rule's weights during a deployment.
resource "aws_iam_role" "ecs_infrastructure" {
  name               = "${local.name}-ecs-infrastructure"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs"].json
}

resource "aws_iam_role_policy_attachment" "ecs_infrastructure" {
  role       = aws_iam_role.ecs_infrastructure.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonECSInfrastructureRolePolicyForLoadBalancers"
}

resource "aws_lb_target_group" "containers" {
  for_each             = toset(["blue", "green"])
  name                 = "${local.name}-ctr-${each.key}"
  port                 = 8000
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 10
  health_check {
    path                = "/health"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "containers" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "containers" {
  listener_arn = aws_lb_listener.containers.arn
  priority     = 1
  action {
    type = "forward"
    forward {
      target_group {
        arn    = aws_lb_target_group.containers["blue"].arn
        weight = 100
      }
      target_group {
        arn    = aws_lb_target_group.containers["green"].arn
        weight = 0
      }
    }
  }
  condition {
    path_pattern { values = ["/*"] }
  }
  lifecycle {
    ignore_changes = [action] # ECS owns the weights
  }
}

resource "aws_ecs_task_definition" "estimate" {
  family                   = "${local.name}-estimate"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.execution.arn
  container_definitions = jsonencode([{
    name         = "estimate"
    image        = "public.ecr.aws/docker/library/python:3.13-alpine"
    essential    = true
    command      = ["python", "-c", file("${path.module}/../app/estimate.py")] # no image build needed for this lab
    portMappings = [{ containerPort = 8000 }]
    environment  = [{ name = "RELEASE", value = "1.0.0" }, { name = "BREAK", value = "0" }]
    logConfiguration = {
      logDriver = "awslogs"
      options   = { awslogs-group = aws_cloudwatch_log_group.containers.name, awslogs-region = var.region, awslogs-stream-prefix = "estimate" }
    }
  }])
}

resource "aws_ecs_service" "estimate" {
  name                              = "estimate"
  cluster                           = aws_ecs_cluster.this.id
  task_definition                   = aws_ecs_task_definition.estimate.arn
  desired_count                     = 2
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = 30

  deployment_configuration {
    strategy             = "CANARY"
    bake_time_in_minutes = 1 # both versions stay up this long after 100%
    canary_configuration {
      canary_percent              = 10
      canary_bake_time_in_minutes = 3
    }
  }
  deployment_circuit_breaker {
    enable   = true # catches a version that can't start
    rollback = true
  }
  alarms { # catches a version that starts and then fails customers
    alarm_names = [aws_cloudwatch_metric_alarm.containers.alarm_name]
    enable      = true
    rollback    = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.containers["blue"].arn
    container_name   = "estimate"
    container_port   = 8000
    advanced_configuration {
      alternate_target_group_arn = aws_lb_target_group.containers["green"].arn
      production_listener_rule   = aws_lb_listener_rule.containers.arn
      role_arn                   = aws_iam_role.ecs_infrastructure.arn
    }
  }

  lifecycle {
    ignore_changes = [task_definition, load_balancer] # releases are made by the team, not by Terraform
  }
  depends_on = [aws_iam_role_policy_attachment.ecs_infrastructure, aws_iam_role_policy_attachment.execution]
}

# Either target group can be the new one, so the alarm adds both.
resource "aws_cloudwatch_metric_alarm" "containers" {
  alarm_name          = "${local.name}-containers-5xx"
  alarm_description   = "Customers are getting errors from the container service"
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 3
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"
  metric_query {
    id          = "total"
    expression  = "SUM(METRICS())"
    label       = "5xx from both target groups"
    return_data = true
  }
  dynamic "metric_query" {
    for_each = aws_lb_target_group.containers
    content {
      id = metric_query.key
      metric {
        namespace   = "AWS/ApplicationELB"
        metric_name = "HTTPCode_Target_5XX_Count"
        period      = 60
        stat        = "Sum"
        dimensions  = { LoadBalancer = aws_lb.this.arn_suffix, TargetGroup = metric_query.value.arn_suffix }
      }
    }
  }
}
