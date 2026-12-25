# The assistant: one Fargate task with the app, the model, and two collectors beside them.
locals {
  registry = "${local.account}.dkr.ecr.${var.region}.amazonaws.com"
  service  = "${local.name}-assistant"
  # The CloudWatch agent takes traces and Application Signals from the app, and hands it the sampling rules.
  cwagent = jsonencode({
    traces = { traces_collected = { application_signals = {} } }
    logs   = { metrics_collected = { application_signals = {} } }
  })
  # The OpenTelemetry collector reads the model server's own Prometheus metrics and writes them to Managed Prometheus.
  otel = yamlencode({
    extensions = { sigv4auth = { region = var.region, service = "aps" } }
    receivers = { prometheus = { config = { global = { scrape_interval = "15s" }, scrape_configs = [{
      job_name = "model", static_configs = [{ targets = ["localhost:8081"], labels = { service = local.service, model = var.model_name } }]
    }] } } }
    exporters = { prometheusremotewrite = { endpoint = "${aws_prometheus_workspace.this.prometheus_endpoint}api/v1/remote_write", auth = { authenticator = "sigv4auth" } } }
    service   = { extensions = ["sigv4auth"], pipelines = { metrics = { receivers = ["prometheus"], exporters = ["prometheusremotewrite"] } } }
  })
  log = { for c in ["app", "model", "cwagent", "otel"] : c => {
    logDriver = "awslogs", options = { awslogs-group = aws_cloudwatch_log_group.app.name, awslogs-region = var.region, awslogs-stream-prefix = c }
  } }
}

resource "aws_cloudwatch_log_group" "app" {
  name              = "/${local.name}/assistant"
  retention_in_days = 3
}

resource "aws_ecs_cluster" "this" {
  name = local.name
}

resource "aws_ecs_task_definition" "this" {
  family                   = local.service
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 4096
  memory                   = 8192
  execution_role_arn       = aws_iam_role.this["execution"].arn
  task_role_arn            = aws_iam_role.this["task"].arn
  container_definitions = jsonencode([
    {
      name         = "app", image = "${local.registry}/${aws_ecr_repository.this["assistant"].name}:${local.tag["assistant"]}", essential = true
      portMappings = [{ containerPort = 8080 }]
      dependsOn    = [{ containerName = "cwagent", condition = "START" }] # the app asks it for the sampling rules
      environment = [for k, v in {
        AWS_REGION                                     = var.region, RETRIEVAL = aws_lambda_function.this["retrieval"].function_name, TOOL = aws_lambda_function.this["tool"].function_name
        MODEL_NAME                                     = var.model_name, RUM_ID = aws_rum_app_monitor.this.app_monitor_id, RUM_POOL = aws_cognito_identity_pool.rum.id
        OTEL_PYTHON_DISTRO                             = "aws_distro", OTEL_PYTHON_CONFIGURATOR = "aws_configurator", OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
        OTEL_METRICS_EXPORTER                          = "none", OTEL_LOGS_EXPORTER = "none"
        OTEL_AWS_APPLICATION_SIGNALS_ENABLED           = "true"
        OTEL_AWS_APPLICATION_SIGNALS_EXPORTER_ENDPOINT = "http://localhost:4316/v1/metrics"
        OTEL_EXPORTER_OTLP_TRACES_ENDPOINT             = "http://localhost:4316/v1/traces"
        OTEL_TRACES_SAMPLER                            = "xray", OTEL_TRACES_SAMPLER_ARG = "endpoint=http://localhost:2000,polling_interval=15" # the default is 300 seconds: a changed rule would take five minutes
        OTEL_RESOURCE_ATTRIBUTES                       = "service.name=${local.service},deployment.environment=production"
      } : { name = k, value = v }]
      logConfiguration = local.log.app
    },
    { name = "model", image = "${local.registry}/${aws_ecr_repository.this["model"].name}:${local.tag["model"]}", essential = true, logConfiguration = local.log.model },
    { name = "cwagent", image = "public.ecr.aws/cloudwatch-agent/cloudwatch-agent:latest", essential = false, logConfiguration = local.log.cwagent
    environment = [{ name = "CW_CONFIG_CONTENT", value = local.cwagent }] },
    { name = "otel", image = "public.ecr.aws/aws-observability/aws-otel-collector:latest", essential = false, logConfiguration = local.log.otel
    environment = [{ name = "AOT_CONFIG_CONTENT", value = local.otel }] },
  ])
}

resource "aws_ecs_service" "this" {
  name                              = "assistant"
  cluster                           = aws_ecs_cluster.this.id
  task_definition                   = aws_ecs_task_definition.this.arn
  launch_type                       = "FARGATE"
  desired_count                     = 1
  health_check_grace_period_seconds = 120
  wait_for_steady_state             = true
  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.app.id]
    assign_public_ip = true
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.app.arn
    container_name   = "app"
    container_port   = 8080
  }
  depends_on = [aws_lb_listener_rule.from_api, terraform_data.images]
}

# ---- retrieval and the tool: two functions over one table
data "archive_file" "fn" {
  for_each    = toset(["retrieval", "tool"])
  type        = "zip"
  source_file = "${path.module}/../app/${each.key}/handler.py"
  output_path = "${path.module}/.build/${each.key}.zip"
}

resource "aws_cloudwatch_log_group" "fn" {
  for_each          = data.archive_file.fn
  name              = "/aws/lambda/${local.name}-${each.key}"
  retention_in_days = 3
}

resource "aws_lambda_function" "this" {
  for_each         = data.archive_file.fn
  function_name    = "${local.name}-${each.key}"
  role             = aws_iam_role.this[each.key].arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.handler"
  filename         = each.value.output_path
  source_code_hash = each.value.output_base64sha256
  timeout          = 20
  memory_size      = 512
  tracing_config { mode = "Active" }
  environment {
    variables = merge({ TABLE = aws_dynamodb_table.this.name }, each.key == "retrieval" ? { FAULT = aws_ssm_parameter.fault.name } : {})
  }
  depends_on = [aws_cloudwatch_log_group.fn]
}

resource "aws_ssm_parameter" "fault" {
  name        = "/${local.name}/retrieval-delay-seconds"
  description = "The fault: extra seconds in every search"
  type        = "String"
  value       = "0"
  lifecycle { ignore_changes = [value] } # lab.py turns it on and off
}

resource "aws_dynamodb_table" "this" {
  name         = local.name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"
  range_key    = "sk"
  attribute {
    name = "pk"
    type = "S"
  }
  attribute {
    name = "sk"
    type = "S"
  }
}

resource "aws_dynamodb_table_item" "this" {
  for_each   = { for r in jsondecode(file("${path.module}/../app/data.json")) : "${r.pk}-${r.sk}" => r }
  table_name = aws_dynamodb_table.this.name
  hash_key   = "pk"
  range_key  = "sk"
  item       = jsonencode({ for k, v in each.value : k => { S = v } })
}

# ---- the front door
resource "aws_api_gateway_rest_api" "this" {
  name = "${local.name}-api"
  endpoint_configuration { types = ["REGIONAL"] }
  body = jsonencode({
    openapi = "3.0.1", info = { title = "${local.name}-api", version = "1" }
    paths = { for p, m in { "/" = "get", "/ask" = "post" } : p => { (m) = {
      responses = {}
      x-amazon-apigateway-integration = {
        type              = "http_proxy", httpMethod = upper(m), uri = "http://${aws_lb.this.dns_name}${p}", timeoutInMillis = 29000
        requestParameters = { "integration.request.header.X-Origin-Key" = "'${random_password.origin.result}'" }
      }
    } } }
  })
}

resource "aws_api_gateway_deployment" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  triggers    = { body = sha1(aws_api_gateway_rest_api.this.body) }
  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "live" {
  rest_api_id          = aws_api_gateway_rest_api.this.id
  deployment_id        = aws_api_gateway_deployment.this.id
  stage_name           = "live"
  xray_tracing_enabled = true # the trace starts here, before our own code
}

resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  stage_name  = aws_api_gateway_stage.live.stage_name
  method_path = "*/*"
  settings {
    metrics_enabled        = true
    throttling_rate_limit  = 5 # the lab has no sign-in, so it has a speed limit
    throttling_burst_limit = 10
  }
}
