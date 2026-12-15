# LINE 5 · Services find each other: AWS Cloud Map + Amazon ECS Service Connect.
# Runs in the shared VPC, in two public subnets, only so Fargate can pull public images without extra endpoints.
# Tasks get public IPs for image pulls; their security group allows nothing in from outside the VPC.
# (In production you'd pull from ECR through VPC endpoints instead.)

locals {
  sc          = var.enable_service_connect ? 1 : 0
  sc_cidr     = "10.44.0.0/16" # the shared VPC
  sc_image    = "public.ecr.aws/docker/library/python:3.12-alpine"
  quotes_code = <<-PY
    import http.server, json, socket
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            body = json.dumps({"service": "quotes-api", "task": socket.gethostname()}).encode()
            self.send_response(200); self.send_header("content-type", "application/json"); self.end_headers(); self.wfile.write(body)
        def log_message(self, *a): pass
    http.server.HTTPServer(("0.0.0.0", 8080), H).serve_forever()
  PY
  caller_code = <<-PY
    import time, urllib.request
    while True:
        try:
            with urllib.request.urlopen("http://quotes-api:8080/", timeout=3) as r:
                print("quotes-api", r.status, r.read().decode(), flush=True)
        except Exception as e:
            print("quotes-api FAILED", type(e).__name__, e, flush=True)
        time.sleep(5)
  PY
}

# The platform runs in the SHARED VPC (shared services). Two public subnets + an internet gateway are added there,
# only so Fargate can pull a public image. The shared VPC's private subnets and the other VPCs are unchanged:
# their route to the group is 10.32.0.0/11 via the Transit Gateway, never this gateway.
resource "aws_internet_gateway" "platform" {
  count  = local.sc
  vpc_id = aws_vpc.this["shared"].id
  tags   = { Name = "${var.name_prefix}-shared-igw" }
}

resource "aws_subnet" "platform" {
  count             = var.enable_service_connect ? 2 : 0
  vpc_id            = aws_vpc.this["shared"].id
  cidr_block        = cidrsubnet(local.sc_cidr, 8, 100 + count.index)
  availability_zone = local.azs[count.index]
  tags              = { Name = "${var.name_prefix}-shared-platform-${count.index}" }
}

resource "aws_route_table" "platform" {
  count  = local.sc
  vpc_id = aws_vpc.this["shared"].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.platform[0].id
  }
  tags = { Name = "${var.name_prefix}-shared-platform-rt" }
}

resource "aws_route_table_association" "platform" {
  count          = var.enable_service_connect ? 2 : 0
  subnet_id      = aws_subnet.platform[count.index].id
  route_table_id = aws_route_table.platform[0].id
}

resource "aws_security_group" "tasks" {
  count       = local.sc
  name        = "${var.name_prefix}-tasks"
  description = "ECS tasks: 8080 from inside the VPC only"
  vpc_id      = aws_vpc.this["shared"].id
  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = [local.sc_cidr]
    description = "Service Connect traffic inside the VPC"
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "image pulls and logs"
  }
}

resource "aws_service_discovery_http_namespace" "claims" {
  count       = local.sc
  name        = "claims.internal"
  description = "Cloud Map namespace for the claims platform (AWS-TRK1.02)"
}

resource "aws_ecs_cluster" "platform" {
  count = local.sc
  name  = "${var.name_prefix}-platform"
  service_connect_defaults { namespace = aws_service_discovery_http_namespace.claims[0].arn }
}

resource "aws_cloudwatch_log_group" "ecs" {
  count             = local.sc
  name              = "/halcyon/trk102/ecs"
  retention_in_days = 3
}

resource "aws_iam_role" "task_exec" {
  count = local.sc
  name  = "${var.name_prefix}-task-exec"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ecs-tasks.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "task_exec" {
  count      = local.sc
  role       = aws_iam_role.task_exec[0].name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

locals {
  ecs_apps = {
    quotes = { code = local.quotes_code, port = true }
    caller = { code = local.caller_code, port = false }
  }
}

resource "aws_ecs_task_definition" "app" {
  for_each                 = var.enable_service_connect ? local.ecs_apps : {}
  family                   = "${var.name_prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.task_exec[0].arn
  runtime_platform {
    cpu_architecture        = "ARM64"
    operating_system_family = "LINUX"
  }
  container_definitions = jsonencode([{
    name         = each.key
    image        = local.sc_image
    essential    = true
    command      = ["python", "-u", "-c", each.value.code]
    portMappings = each.value.port ? [{ name = "http", containerPort = 8080, protocol = "tcp", appProtocol = "http" }] : []
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs[0].name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = each.key
      }
    }
  }])
}

resource "aws_ecs_service" "quotes" {
  count           = local.sc
  name            = "quotes-api"
  cluster         = aws_ecs_cluster.platform[0].id
  task_definition = aws_ecs_task_definition.app["quotes"].arn
  desired_count   = 1
  launch_type     = "FARGATE"
  network_configuration {
    subnets          = aws_subnet.platform[*].id
    security_groups  = [aws_security_group.tasks[0].id]
    assign_public_ip = true
  }
  # Server side: registers "quotes-api" in Cloud Map and answers on the short name quotes-api:8080
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.claims[0].arn
    service {
      port_name      = "http"
      discovery_name = "quotes-api"
      client_alias {
        port     = 8080
        dns_name = "quotes-api"
      }
    }
    log_configuration {
      log_driver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs[0].name
        "awslogs-region"        = var.region
        "awslogs-stream-prefix" = "sc-proxy-quotes"
      }
    }
  }
}

resource "aws_ecs_service" "caller" {
  count           = local.sc
  name            = "quotes-caller"
  cluster         = aws_ecs_cluster.platform[0].id
  task_definition = aws_ecs_task_definition.app["caller"].arn
  desired_count   = 1
  launch_type     = "FARGATE"
  network_configuration {
    subnets          = aws_subnet.platform[*].id
    security_groups  = [aws_security_group.tasks[0].id]
    assign_public_ip = true
  }
  # Client side only: gets the proxy that resolves quotes-api, nothing registered
  service_connect_configuration {
    enabled   = true
    namespace = aws_service_discovery_http_namespace.claims[0].arn
  }
  depends_on = [aws_ecs_service.quotes]
}
