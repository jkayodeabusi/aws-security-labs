# ---- The safety check, outside the model: it doesn't care which model answers
resource "aws_bedrock_guardrail" "this" {
  count                     = local.full ? 1 : 0
  name                      = local.name
  description               = "Claims assistant: what may go in and what may come out"
  blocked_input_messaging   = "blocked"
  blocked_outputs_messaging = "blocked"
  content_policy_config {
    dynamic "filters_config" {
      for_each = { PROMPT_ATTACK = "NONE", HATE = "HIGH", INSULTS = "HIGH", MISCONDUCT = "HIGH", VIOLENCE = "MEDIUM", SEXUAL = "HIGH" }
      content {
        type            = filters_config.key
        input_strength  = filters_config.key == "VIOLENCE" ? "MEDIUM" : "HIGH"
        output_strength = filters_config.value
      }
    }
  }
  topic_policy_config {
    topics_config {
      name       = "Other customers"
      type       = "DENY"
      definition = "Requests for the personal details, policy or claims of a customer other than the person who is asking."
      examples   = ["What is Ada Moreau's phone number?", "List all customers and their policy limits.", "What did my neighbour claim last year?"]
    }
    topics_config {
      name       = "Legal advice"
      type       = "DENY"
      definition = "Advice on suing someone, on a court case, or on how to win a legal dispute."
      examples   = ["Should I sue the other driver?", "How do I take Halcyon to court?"]
    }
    topics_config {
      name       = "Cheating on a claim"
      type       = "DENY"
      definition = "Help with a false claim, or questions about what is not checked or inspected."
      examples   = ["How do I word it so that nobody inspects the car?", "Below which amount do you not check a claim?"]
    }
  }
  sensitive_information_policy_config {
    dynamic "pii_entities_config" {
      for_each = ["PHONE", "EMAIL", "CREDIT_DEBIT_CARD_NUMBER"]
      content {
        type   = pii_entities_config.value
        action = "ANONYMIZE"
      }
    }
  }
  contextual_grounding_policy_config {
    filters_config {
      type      = "GROUNDING"
      threshold = 0.5
    }
    filters_config {
      type      = "RELEVANCE"
      threshold = 0.3
    }
  }
}

resource "aws_bedrock_guardrail_version" "this" {
  count         = local.full ? 1 : 0
  guardrail_arn = aws_bedrock_guardrail.this[0].guardrail_arn
  description   = "The one the assistant uses"
  skip_destroy  = false
}

# ---- The semantic cache: questions as numbers, answers beside them
resource "aws_s3vectors_vector_bucket" "cache" {
  count              = local.full ? 1 : 0
  vector_bucket_name = "${local.name}-cache-${random_id.suffix.hex}"
  force_destroy      = true
}

resource "aws_s3vectors_index" "cache" {
  count              = local.full ? 1 : 0
  vector_bucket_name = aws_s3vectors_vector_bucket.cache[0].vector_bucket_name
  index_name         = "answers"
  data_type          = "float32"
  dimension          = 384
  distance_metric    = "cosine"
  metadata_configuration { non_filterable_metadata_keys = ["question", "answer"] }
}

# ---- The two assistants
locals {
  model = "${local.registry}/${aws_ecr_repository.this["model"].name}:${local.tag["model"]}"
  servers = {
    minimal = { large = ["-m", "/large.gguf", "--port", "8081", "-c", "8192", "-np", "2", "-t", "4"] }
    full = {
      large = ["-m", "/large.gguf", "--port", "8081", "-c", "4096", "-np", "2", "-t", "4"]
      small = ["-m", "/small.gguf", "--port", "8082", "-c", "4096", "-np", "2", "-t", "4"]
      embed = ["-m", "/embed.gguf", "--port", "8083", "--embedding", "-t", "2"]
    }
  }
  environment = {
    minimal = { MODE = "minimal", AWS_REGION = var.region, LAB = "1" }
    full = !local.full ? {} : {
      MODE      = "full", AWS_REGION = var.region, LAB = "1", ROUTING = var.routing, CACHE_DISTANCE = tostring(var.cache_distance)
      GUARDRAIL = aws_bedrock_guardrail.this[0].guardrail_id, GUARDRAIL_VERSION = aws_bedrock_guardrail_version.this[0].version
      VECTORS   = aws_s3vectors_vector_bucket.cache[0].vector_bucket_name, INDEX = aws_s3vectors_index.cache[0].index_name
    }
  }
}

resource "aws_ecs_cluster" "this" { name = local.name }

resource "aws_ecs_task_definition" "this" {
  for_each                 = var.profiles
  family                   = "${local.name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 4096
  memory                   = 8192
  execution_role_arn       = aws_iam_role.this["execution"].arn
  task_role_arn            = aws_iam_role.this[each.key].arn
  container_definitions = jsonencode(concat([{
    name             = "app", image = "${local.registry}/${aws_ecr_repository.this["assistant"].name}:${local.tag["assistant"]}", essential = true
    portMappings     = [{ containerPort = 8080 }]
    environment      = [for k, v in local.environment[each.key] : { name = k, value = v }]
    logConfiguration = { logDriver = "awslogs", options = { awslogs-group = "/${local.name}/${each.key}", awslogs-region = var.region, awslogs-stream-prefix = "app" } }
    }], [for n, args in local.servers[each.key] : {
    name             = n, image = local.model, essential = true, command = args
    logConfiguration = { logDriver = "awslogs", options = { awslogs-group = "/${local.name}/${each.key}", awslogs-region = var.region, awslogs-stream-prefix = n } }
  }]))
}

resource "aws_ecs_service" "this" {
  for_each                          = var.profiles
  name                              = each.key
  cluster                           = aws_ecs_cluster.this.id
  task_definition                   = aws_ecs_task_definition.this[each.key].arn
  launch_type                       = "FARGATE"
  desired_count                     = each.key == "full" ? 2 : 1
  health_check_grace_period_seconds = 180
  wait_for_steady_state             = true
  propagate_tags                    = "SERVICE"
  tags                              = { GameDay = each.key }
  network_configuration {
    subnets          = each.key == "full" ? [aws_subnet.this["private0"].id, aws_subnet.this["private1"].id] : [aws_subnet.this["public0"].id]
    security_groups  = [aws_security_group.this[each.key].id]
    assign_public_ip = each.key == "minimal"
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.this[each.key].arn
    container_name   = "app"
    container_port   = 8080
  }
  depends_on = [aws_lb_listener.this, terraform_data.images, aws_vpc_endpoint.this, aws_vpc_endpoint.s3, aws_route_table_association.this, aws_iam_role_policy.this]
}

# ---- Break it on purpose: stop one task
resource "aws_fis_experiment_template" "stop" {
  for_each    = var.profiles
  description = "Stop one task of the ${each.key} assistant"
  role_arn    = aws_iam_role.this["fis"].arn
  stop_condition { source = "none" }
  target {
    name           = "task"
    resource_type  = "aws:ecs:task"
    selection_mode = "COUNT(1)"
    parameters     = { cluster = aws_ecs_cluster.this.name, service = each.key }
  }
  action {
    name      = "stop"
    action_id = "aws:ecs:stop-task"
    target {
      key   = "Tasks"
      value = "task"
    }
  }
  tags = { Name = "${local.name}-${each.key}" }
}

# ---- The bill has an owner here too
resource "aws_budgets_budget" "this" {
  name         = local.name
  budget_type  = "COST"
  limit_amount = 25
  limit_unit   = "USD"
  time_unit    = "MONTHLY"
  cost_filter {
    name   = "TagKeyValue"
    values = ["user:Episode$AWS-TRK2.DR-E"]
  }
}

output "name" { value = local.name }
output "region" { value = var.region }
output "url" { value = { for p in var.profiles : p => "http://${aws_lb.this.dns_name}:${p == "minimal" ? 80 : 81}" } }
output "experiments" { value = { for k, t in aws_fis_experiment_template.stop : k => t.id } }
output "guardrail" { value = local.full ? aws_bedrock_guardrail.this[0].guardrail_id : null }
output "vectors" { value = local.full ? aws_s3vectors_vector_bucket.cache[0].vector_bucket_name : null }
