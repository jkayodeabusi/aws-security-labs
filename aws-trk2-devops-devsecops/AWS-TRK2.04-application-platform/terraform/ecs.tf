# Team 1 (claims API) and team 2 (rates): long-running services on Amazon ECS with Fargate.
resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_service_discovery_http_namespace" "this" {
  name = local.name
}

resource "aws_cloudwatch_log_group" "ecs" {
  name              = "/halcyon/trk204/ecs"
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

# Only the claims API may call the model. The rates service has no task role at all.
resource "aws_iam_role" "claims_task" {
  name               = "${local.name}-claims-task"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs-tasks"].json
}

resource "aws_iam_role_policy" "claims_task" {
  name   = "one-model"
  role   = aws_iam_role.claims_task.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "bedrock:InvokeModel", Resource = "arn:aws:bedrock:${var.region}::foundation-model/${var.bedrock_model_id}" }] })
}

locals {
  services = {
    rates  = { role = null, env = [{ name = "MODE", value = "rates" }] }
    claims = { role = aws_iam_role.claims_task.arn, env = [{ name = "MODE", value = "claims" }, { name = "RATES_URL", value = "http://rates:8000" }, { name = "MODEL", value = var.bedrock_model_id }] }
  }
}

resource "aws_ecs_task_definition" "svc" {
  for_each                 = local.services
  family                   = "${local.name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = each.value.role
  container_definitions = jsonencode([{
    name                   = each.key
    image                  = "${aws_ecr_repository.own["claims"].repository_url}:1.0.0"
    essential              = true
    user                   = "1000"
    readonlyRootFilesystem = true
    portMappings           = [{ name = "http", containerPort = 8000, appProtocol = "http" }]
    environment            = each.value.env
    logConfiguration = {
      logDriver = "awslogs"
      options   = { awslogs-group = aws_cloudwatch_log_group.ecs.name, awslogs-region = var.region, awslogs-stream-prefix = each.key }
    }
  }])
}

resource "aws_lb_target_group" "claims" {
  name                 = "${local.name}-claims"
  port                 = 8000
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 10
  health_check {
    path              = "/health"
    interval          = 10
    healthy_threshold = 2
  }
}

resource "aws_lb_listener" "claims" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.claims.arn
  }
}

resource "aws_ecs_service" "rates" {
  name            = "rates"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.svc["rates"].arn
  desired_count   = 1
  launch_type     = "FARGATE"
  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.this.arn
    service {
      port_name = "http"
      client_alias {
        dns_name = "rates" # other services call http://rates:8000
        port     = 8000
      }
    }
  }
}

resource "aws_ecs_service" "claims" {
  name            = "claims"
  cluster         = aws_ecs_cluster.this.id
  task_definition = aws_ecs_task_definition.svc["claims"].arn
  desired_count   = 1
  launch_type     = "FARGATE"
  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.this.arn
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.claims.arn
    container_name   = "claims"
    container_port   = 8000
  }
  depends_on = [aws_lb_listener.claims, aws_ecs_service.rates] # a client only knows names that existed when it started
}

# Team 5 (partner portal): ECS Express Mode. Terraform only prepares its two roles; one command creates the service.
resource "aws_iam_role" "express" {
  name               = "${local.name}-express-infrastructure"
  assume_role_policy = data.aws_iam_policy_document.assume["ecs"].json
}

resource "aws_iam_role_policy_attachment" "express" {
  role       = aws_iam_role.express.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSInfrastructureRoleforExpressGatewayServices"
}
