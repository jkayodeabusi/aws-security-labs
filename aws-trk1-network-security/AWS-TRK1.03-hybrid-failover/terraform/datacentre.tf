# ---------------------------------------------------------------------------
# The simulated data centre: one VPC with an internet gateway (it stands in for the data centre's own
# internet line) and one Ubuntu router. The router is the customer gateway: IPsec, BGP, DNS and the archive.
# ---------------------------------------------------------------------------
resource "aws_vpc" "dc" {
  cidr_block           = local.dc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.name}-datacentre", Role = "simulated data centre" }
}

resource "aws_internet_gateway" "dc" {
  vpc_id = aws_vpc.dc.id
  tags   = { Name = "${local.name}-datacentre-line" }
}

resource "aws_subnet" "dc" {
  vpc_id            = aws_vpc.dc.id
  cidr_block        = "172.16.1.0/24"
  availability_zone = local.azs[0]
  tags              = { Name = "${local.name}-datacentre-lan" }
}

resource "aws_route_table" "dc" {
  vpc_id = aws_vpc.dc.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.dc.id
  }
  tags = { Name = "${local.name}-datacentre" }
}

resource "aws_route_table_association" "dc" {
  subnet_id      = aws_subnet.dc.id
  route_table_id = aws_route_table.dc.id
}

# IKE (UDP 500) and NAT-T (UDP 4500) from the two AWS tunnel endpoints only. Traffic inside the tunnels
# arrives encrypted inside these packets, so the security group never sees it.
resource "aws_security_group" "router" {
  name        = "${local.name}-router"
  description = "Data-centre router: IPsec from the two AWS VPN endpoints only"
  vpc_id      = aws_vpc.dc.id

  dynamic "ingress" {
    for_each = { ike = 500, natt = 4500 }
    content {
      description = "IPsec ${ingress.key} from the AWS tunnel endpoints"
      from_port   = ingress.value
      to_port     = ingress.value
      protocol    = "udp"
      cidr_blocks = ["${aws_vpn_connection.dc.tunnel1_address}/32", "${aws_vpn_connection.dc.tunnel2_address}/32"]
    }
  }

  egress {
    description = "Out to the internet (packages, SSM, the AWS tunnel endpoints)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# The router's network interface and public IP exist BEFORE the instance, so the customer gateway can use
# the IP and the router boots with internet access.
resource "aws_network_interface" "router" {
  subnet_id         = aws_subnet.dc.id
  private_ips       = [local.router_ip]
  security_groups   = [aws_security_group.router.id]
  source_dest_check = false
  tags              = { Name = "${local.name}-router" }
}

resource "aws_eip" "router" {
  domain = "vpc"
  tags   = { Name = "${local.name}-router" }
}

resource "aws_eip_association" "router" {
  allocation_id        = aws_eip.router.id
  network_interface_id = aws_network_interface.router.id
}

data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "router" {
  name               = "${local.name}-router"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

resource "aws_iam_role_policy_attachment" "router_ssm" {
  role       = aws_iam_role.router.name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "router" {
  name = "${local.name}-router"
  role = aws_iam_role.router.name
}

locals {
  archive_files = merge(
    { for f in fileset("${path.module}/../data/archive", "**") : f => filebase64("${path.module}/../data/archive/${f}") }
  )
}

resource "aws_instance" "router" {
  ami                  = data.aws_ssm_parameter.ubuntu.value
  instance_type        = var.router_instance_type
  iam_instance_profile = aws_iam_instance_profile.router.name

  primary_network_interface {
    network_interface_id = aws_network_interface.router.id
  }

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_size = 10
    volume_type = "gp3"
    encrypted   = true
  }

  user_data_replace_on_change = true
  user_data = templatefile("${path.module}/templates/router.sh.tftpl", {
    eip           = aws_eip.router.public_ip
    router_ip     = local.router_ip
    dc_cidr       = local.dc_cidr
    dc_asn        = var.dc_asn
    tgw_asn       = var.tgw_asn
    t1_outside    = aws_vpn_connection.dc.tunnel1_address
    t2_outside    = aws_vpn_connection.dc.tunnel2_address
    t1_cgw        = aws_vpn_connection.dc.tunnel1_cgw_inside_address
    t1_aws        = aws_vpn_connection.dc.tunnel1_vgw_inside_address
    t2_cgw        = aws_vpn_connection.dc.tunnel2_cgw_inside_address
    t2_aws        = aws_vpn_connection.dc.tunnel2_vgw_inside_address
    psk1          = "k${random_password.psk1.result}"
    psk2          = "k${random_password.psk2.result}"
    inbound_ips   = local.inbound_ips
    archive_files = local.archive_files
  })

  depends_on = [aws_eip_association.router, aws_route_table_association.dc]
  tags       = { Name = "${local.name}-datacentre-router" }
}
