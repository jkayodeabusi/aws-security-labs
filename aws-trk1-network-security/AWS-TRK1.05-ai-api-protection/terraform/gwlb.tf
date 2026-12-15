# ---------------------------------------------------------------------------
# Option: the other inspection model. A Gateway Load Balancer sends traffic, wrapped in GENEVE (UDP 6081),
# to a fleet of third-party appliances. The stand-in here is a Linux host that LOGS each GENEVE packet's inner
# source and destination but doesn't send traffic back (a real appliance inspects and returns it).
# Only test traffic to 198.51.100.0/24 (a documentation range) is routed through it.
# ---------------------------------------------------------------------------
locals { gw = var.enable_door2 && var.enable_gwlb_appliance ? 1 : 0 }

resource "aws_subnet" "appliance" {
  count             = local.gw
  vpc_id            = aws_vpc.research[0].id
  cidr_block        = "10.61.2.0/24"
  availability_zone = local.az
  tags              = { Name = "${local.name}-appliance" }
}

resource "aws_subnet" "gwlbe" {
  count             = local.gw
  vpc_id            = aws_vpc.research[0].id
  cidr_block        = "10.61.3.0/28"
  availability_zone = local.az
  tags              = { Name = "${local.name}-gwlb-endpoint" }
}

resource "aws_route_table_association" "appliance" {
  count          = local.gw
  subnet_id      = aws_subnet.appliance[0].id
  route_table_id = aws_route_table.notebook[0].id # same egress path (SSM through the firewall)
}

resource "aws_security_group" "appliance" {
  count       = local.gw
  name        = "${local.name}-appliance"
  description = "GENEVE from the GWLB and its health check"
  vpc_id      = aws_vpc.research[0].id
  ingress {
    description = "GENEVE"
    from_port   = 6081
    to_port     = 6081
    protocol    = "udp"
    cidr_blocks = ["10.61.2.0/24"]
  }
  ingress {
    description = "Health check"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["10.61.2.0/24"]
  }
  egress {
    description = "Out through the firewall"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_instance" "appliance" {
  count                  = local.gw
  ami                    = data.aws_ssm_parameter.al2023.value
  instance_type          = "t4g.micro"
  subnet_id              = aws_subnet.appliance[0].id
  vpc_security_group_ids = [aws_security_group.appliance[0].id]
  iam_instance_profile   = aws_iam_instance_profile.notebook[0].name
  source_dest_check      = false
  metadata_options { http_tokens = "required" }
  user_data_replace_on_change = true
  user_data                   = file("${path.module}/../app/appliance.sh")
  tags                        = { Name = "${local.name}-appliance-standin" }
  depends_on                  = [aws_instance.notebook]
}

resource "aws_lb" "gwlb" {
  count              = local.gw
  name               = "${local.name}-gwlb"
  load_balancer_type = "gateway"
  subnets            = [aws_subnet.appliance[0].id]
}

resource "aws_lb_target_group" "appliance" {
  count       = local.gw
  name        = "${local.name}-appl"
  port        = 6081
  protocol    = "GENEVE"
  vpc_id      = aws_vpc.research[0].id
  target_type = "instance"
  health_check {
    protocol = "HTTP"
    port     = "80"
    path     = "/"
  }
}

resource "aws_lb_target_group_attachment" "appliance" {
  count            = local.gw
  target_group_arn = aws_lb_target_group.appliance[0].arn
  target_id        = aws_instance.appliance[0].id
}

resource "aws_lb_listener" "gwlb" {
  count             = local.gw
  load_balancer_arn = aws_lb.gwlb[0].arn
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.appliance[0].arn
  }
}

resource "aws_vpc_endpoint_service" "gwlb" {
  count                      = local.gw
  acceptance_required        = false
  gateway_load_balancer_arns = [aws_lb.gwlb[0].arn]
}

resource "aws_vpc_endpoint" "gwlbe" {
  count             = local.gw
  service_name      = aws_vpc_endpoint_service.gwlb[0].service_name
  vpc_endpoint_type = "GatewayLoadBalancer"
  vpc_id            = aws_vpc.research[0].id
  subnet_ids        = [aws_subnet.gwlbe[0].id]
}

resource "aws_route" "to_appliance" {
  count                  = local.gw
  route_table_id         = aws_route_table.notebook[0].id
  destination_cidr_block = "198.51.100.0/24"
  vpc_endpoint_id        = aws_vpc_endpoint.gwlbe[0].id
}
