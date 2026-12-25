# ---- Two kinds of subnets. Public: the load balancer and the demo. Private: no route to the internet at all.
resource "aws_vpc" "this" {
  cidr_block           = "10.74.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = local.name }
}

resource "aws_subnet" "this" {
  for_each          = { public0 = 0, public1 = 1, private0 = 10, private1 = 11 }
  vpc_id            = aws_vpc.this.id
  cidr_block        = cidrsubnet("10.74.0.0/16", 8, each.value)
  availability_zone = data.aws_availability_zones.up.names[each.value % 10]
  tags              = { Name = "${local.name}-${each.key}" }
}

resource "aws_internet_gateway" "this" { vpc_id = aws_vpc.this.id }

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${local.name}-public" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id # no routes: nothing gets out except through the endpoints below
  tags   = { Name = "${local.name}-private" }
}

resource "aws_route_table_association" "this" {
  for_each       = aws_subnet.this
  subnet_id      = each.value.id
  route_table_id = startswith(each.key, "public") ? aws_route_table.public.id : aws_route_table.private.id
}

resource "aws_security_group" "this" {
  for_each    = { alb = "You only", minimal = "The load balancer; out to everywhere", full = "The load balancer; out to the endpoints only", endpoints = "The two assistants only" }
  name        = "${local.name}-${each.key}"
  description = each.value
  vpc_id      = aws_vpc.this.id
}

resource "aws_vpc_security_group_ingress_rule" "you" {
  for_each          = { 80 = 80, 81 = 81 }
  security_group_id = aws_security_group.this["alb"].id
  cidr_ipv4         = var.allowed_cidr
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

resource "aws_vpc_security_group_egress_rule" "alb" {
  for_each                     = toset(["minimal", "full"])
  security_group_id            = aws_security_group.this["alb"].id
  referenced_security_group_id = aws_security_group.this[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "app" {
  for_each                     = toset(["minimal", "full"])
  security_group_id            = aws_security_group.this[each.key].id
  referenced_security_group_id = aws_security_group.this["alb"].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "minimal" {
  security_group_id = aws_security_group.this["minimal"].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "full" {
  security_group_id            = aws_security_group.this["full"].id
  referenced_security_group_id = aws_security_group.this["endpoints"].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_security_group_egress_rule" "full_s3" {
  security_group_id = aws_security_group.this["full"].id
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id # image layers live in S3
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# Private DNS counts for the whole VPC: with the endpoints up, the demo finds the image registry behind them too.
# So both may knock. What the full version may do is decided by its role and by the endpoint policy.
resource "aws_vpc_security_group_ingress_rule" "endpoints" {
  for_each                     = toset(["minimal", "full"])
  security_group_id            = aws_security_group.this["endpoints"].id
  referenced_security_group_id = aws_security_group.this[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
}

resource "aws_vpc_endpoint" "this" {
  for_each            = local.full ? toset(["bedrock-runtime", "s3vectors", "ecr.api", "ecr.dkr", "logs"]) : []
  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.region}.${each.key}"
  vpc_endpoint_type   = "Interface"
  private_dns_enabled = true
  subnet_ids          = [aws_subnet.this["private0"].id, aws_subnet.this["private1"].id]
  security_group_ids  = [aws_security_group.this["endpoints"].id]
  policy = each.key != "bedrock-runtime" ? null : jsonencode({ Version = "2012-10-17", Statement = [{
    Effect = "Allow", Principal = "*", Action = "bedrock:ApplyGuardrail", Resource = aws_bedrock_guardrail.this[0].guardrail_arn # this door leads to our guardrail and nothing else
  }] })
  tags = { Name = "${local.name}-${each.key}" }
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.private.id]
  tags              = { Name = "${local.name}-s3" }
}

resource "aws_lb" "this" {
  name               = local.name
  load_balancer_type = "application"
  security_groups    = [aws_security_group.this["alb"].id]
  subnets            = [aws_subnet.this["public0"].id, aws_subnet.this["public1"].id]
  idle_timeout       = 180
}

resource "aws_lb_target_group" "this" {
  for_each             = var.profiles
  name                 = "${local.name}-${each.key}"
  port                 = 8080
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = aws_vpc.this.id
  deregistration_delay = 10
  health_check {
    path                = "/healthz"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_listener" "this" {
  for_each          = var.profiles
  load_balancer_arn = aws_lb.this.arn
  port              = each.key == "minimal" ? 80 : 81
  protocol          = "HTTP" # a lab without a domain of its own. In production: HTTPS and a sign-in
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[each.key].arn
  }
}

moved {
  from = aws_vpc_security_group_ingress_rule.endpoints
  to   = aws_vpc_security_group_ingress_rule.endpoints["full"]
}
